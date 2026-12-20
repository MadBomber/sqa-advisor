# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockRecommendations < RubyLLM::Tool
        include YahooFinance
        include SourceChain
        include AlphaVantageSource
        include FinvizSource

        description "Get analyst recommendations for a stock: consensus rating (Strong Buy to Strong Sell " \
                    "counts per period) and the 10 most recent analyst upgrades/downgrades. Tries Yahoo " \
                    "Finance, then Finviz (consensus score, mean target, rating changes), then Alpha " \
                    "Vantage (current rating counts and mean target price only, no upgrade/downgrade " \
                    "history); the answer's source says which one answered."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"

        RATINGS = { strong_buy: "strongBuy", buy: "buy", hold: "hold", sell: "sell", strong_sell: "strongSell" }.freeze
        AV_RATINGS = {
          strong_buy: "AnalystRatingStrongBuy", buy: "AnalystRatingBuy", hold: "AnalystRatingHold",
          sell: "AnalystRatingSell", strong_sell: "AnalystRatingStrongSell"
        }.freeze
        ACTION_FIELDS = {
          date: ["epochGradeDate", :date], firm: "firm", from_grade: "fromGrade", to_grade: "toGrade", action: "action"
        }.freeze
        TARGET_FIELDS = {
          analyst_recommendation: "recommendationKey", average_analyst_score: ["recommendationMean", :round_2],
          number_of_analysts: "numberOfAnalystOpinions", target_price_high: "targetHighPrice",
          target_price_low: "targetLowPrice", target_price_mean: "targetMeanPrice", target_price_median: "targetMedianPrice"
        }.freeze
        RECENT_ACTIONS = 10
        FINVIZ_NOTE = "Finviz score: 1 = strong buy, 3 = hold, 5 = strong sell."
        AV_NOTE = "Alpha Vantage gives today's rating counts and mean target only: no history of upgrades or downgrades."

        def execute(symbol:)
          symbol = symbol.upcase.strip
          first_answer("recommendations", symbol, [
                         ["Yahoo Finance", lambda {
                           recommendations(quote_summary(symbol, %w[recommendationTrend upgradeDowngradeHistory financialData]))
                         }],
                         [FinvizSource::NAME, -> { finviz_recommendations(finviz_quote(symbol)) }],
                         [AlphaVantageSource::NAME, -> { av_recommendations(av_overview(symbol)) }]
                       ])
        end

        # The tool's output for a Yahoo quoteSummary answer.
        #
        # @param data [Hash] the recommendationTrend, upgradeDowngradeHistory and financialData modules
        # @return [Hash]
        # @raise [RuntimeError] when Yahoo has no ratings and no targets
        def recommendations(data)
          trend   = data.dig("recommendationTrend", "trend") || []
          history = data.dig("upgradeDowngradeHistory", "history") || []
          targets = fields(data["financialData"], TARGET_FIELDS)
          raise "returned no data" if trend.empty? && history.empty? && targets.empty?

          { **targets, consensus_by_period: trend.map { consensus_row(it) },
            recent_analyst_actions: history.first(RECENT_ACTIONS).map { fields(it, ACTION_FIELDS) } }
        end

        # @param quote [SQA::Finviz::Quote]
        # @return [Hash] consensus score (1 strong buy .. 5 strong sell), mean target, rating changes
        # @raise [RuntimeError] when Finviz shows no analyst coverage
        def finviz_recommendations(quote)
          score   = quote.number(:recom)
          changes = quote.ratings.first(RECENT_ACTIONS).map { it.merge(date: it[:date]&.iso8601) }
          raise "shows no analyst coverage for this symbol" if score.nil? && changes.empty?

          { average_analyst_score: score, target_price_mean: quote.number(:target_price),
            recent_analyst_actions: changes, note: FINVIZ_NOTE }.compact
        end

        # @param overview [Hash] Alpha Vantage OVERVIEW, numbers parsed
        # @return [Hash]
        # @raise [RuntimeError] when it has no analyst figures
        def av_recommendations(overview)
          counts = fields(overview, AV_RATINGS).transform_values(&:to_i)
          target = overview["AnalystTargetPrice"]
          raise "has no analyst ratings for this symbol" if counts.values.sum.zero? && !target.is_a?(Numeric)

          { target_price_mean: target, consensus_by_period: [{ period: "current", **counts, total: counts.values.sum }],
            note: AV_NOTE }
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
