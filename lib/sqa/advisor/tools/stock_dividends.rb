# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockDividends < RubyLLM::Tool
        include YahooFinance
        include FmpFallback

        description "Get dividend information for a stock: annual dividend rate, yield, payout ratio, " \
                    "5-year average yield, ex-dividend date, and last dividend amount."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, JNJ, KO)"

        # With an FMP key this tool still answers while Yahoo is rate-limiting.
        def self.failure_source = FmpFallback.available? ? "Stock Dividends" : "Yahoo Finance"

        DETAIL_FIELDS = {
          annual_dividend_rate: ["dividendRate", :round_4], dividend_yield: ["dividendYield", :percent],
          payout_ratio: ["payoutRatio", :percent], five_year_avg_yield: ["fiveYearAvgDividendYield", :points],
          ex_dividend_date: ["exDividendDate", :date]
        }.freeze
        STATS_FIELDS = {
          last_dividend_date: ["lastDividendDate", :date], last_dividend_value: ["lastDividendValue", :round_4],
          last_split_date: ["lastSplitDate", :date], last_split_factor: "lastSplitFactor"
        }.freeze
        NO_DIVIDEND = "This company does not currently pay a dividend."

        def execute(symbol:)
          symbol = symbol.upcase.strip
          JSON.generate(dividend_info(symbol, quote_summary(symbol, %w[summaryDetail defaultKeyStatistics])))
        rescue StandardError => e
          fallback_dividends(symbol, e)
        end

        # The tool's output for a Yahoo quoteSummary answer.
        #
        # @param symbol [String]
        # @param data [Hash] the summaryDetail and defaultKeyStatistics modules
        # @return [Hash]
        def dividend_info(symbol, data)
          detail = data["summaryDetail"]
          pays   = raw_value(detail, "dividendRate").to_f.positive?
          result = { symbol: symbol, pays_dividend: pays, **fields(detail, DETAIL_FIELDS),
                     **fields(data["defaultKeyStatistics"], STATS_FIELDS) }
          result[:note] = NO_DIVIDEND unless pays
          result
        end

        # Dividend history from FMP after Yahoo failed, as JSON, or an error string.
        def fallback_dividends(symbol, yahoo_error)
          message = "Error fetching dividend info for #{symbol}: #{yahoo_error.message}"
          return message unless FmpFallback.available?

          JSON.generate({ symbol: symbol, source: FmpFallback::SOURCE, **fmp_dividends(symbol) })
        rescue StandardError => e
          "#{message}; FMP fallback also failed: #{e.message}"
        end
      end
    end
  end
end
