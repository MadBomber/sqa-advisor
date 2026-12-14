# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockRecommendations < RubyLLM::Tool
        include YahooFinance

        description "Get analyst recommendations for a stock: consensus rating (Strong Buy to Strong Sell " \
                    "counts per period) and the 10 most recent analyst upgrades/downgrades."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"

        RATINGS = { strong_buy: "strongBuy", buy: "buy", hold: "hold", sell: "sell", strong_sell: "strongSell" }.freeze
        ACTION_FIELDS = {
          date: ["epochGradeDate", :date], firm: "firm", from_grade: "fromGrade", to_grade: "toGrade", action: "action"
        }.freeze
        TARGET_FIELDS = {
          analyst_recommendation: "recommendationKey", average_analyst_score: ["recommendationMean", :round_2],
          number_of_analysts: "numberOfAnalystOpinions", target_price_high: "targetHighPrice",
          target_price_low: "targetLowPrice", target_price_mean: "targetMeanPrice", target_price_median: "targetMedianPrice"
        }.freeze
        RECENT_ACTIONS = 10

        def execute(symbol:)
          symbol = symbol.upcase.strip
          data   = quote_summary(symbol, %w[recommendationTrend upgradeDowngradeHistory financialData])
          JSON.generate(recommendations(symbol, data))
        rescue StandardError => e
          "Error fetching recommendations for #{symbol}: #{e.message}"
        end

        # The tool's output for a Yahoo quoteSummary answer.
        #
        # @param symbol [String]
        # @param data [Hash] the recommendationTrend, upgradeDowngradeHistory and financialData modules
        # @return [Hash]
        def recommendations(symbol, data)
          trend   = data.dig("recommendationTrend", "trend") || []
          history = data.dig("upgradeDowngradeHistory", "history") || []

          { symbol: symbol, **fields(data["financialData"], TARGET_FIELDS),
            consensus_by_period: trend.map { consensus_row(it) },
            recent_analyst_actions: history.first(RECENT_ACTIONS).map { fields(it, ACTION_FIELDS) } }
        end

        # One period's rating counts and their total.
        #
        # @param period [Hash] a recommendationTrend entry
        # @return [Hash]
        def consensus_row(period)
          counts = fields(period, RATINGS)
          { period: period["period"], **counts, total: counts.values.sum }.compact
        end
      end
    end
  end
end
