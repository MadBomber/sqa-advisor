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

        def execute(symbol:)
          symbol = symbol.upcase.strip
          data   = quote_summary(symbol, %w[summaryDetail defaultKeyStatistics])

          detail = data["summaryDetail"]        || {}
          stats  = data["defaultKeyStatistics"] || {}

          div_rate  = raw_value(detail, "dividendRate")
          div_yield = raw_value(detail, "dividendYield")
          payout    = raw_value(detail, "payoutRatio")
          avg_yield = raw_value(detail, "fiveYearAvgDividendYield")

          result = {
            symbol: symbol,
            pays_dividend: !div_rate.nil? && div_rate.to_f.positive?,
            annual_dividend_rate: div_rate&.round(4),
            dividend_yield: div_yield ? "#{(div_yield.to_f * 100).round(2)}%" : nil,
            payout_ratio: payout ? "#{(payout.to_f * 100).round(2)}%" : nil,
            five_year_avg_yield: avg_yield ? "#{avg_yield.to_f.round(2)}%" : nil,
            ex_dividend_date: epoch_to_date(raw_value(detail, "exDividendDate")),
            last_dividend_date: epoch_to_date(raw_value(stats,  "lastDividendDate")),
            last_dividend_value: raw_value(stats, "lastDividendValue")&.round(4),
            last_split_date: epoch_to_date(raw_value(stats, "lastSplitDate")),
            last_split_factor: stats["lastSplitFactor"]
          }.compact

          result[:note] = "This company does not currently pay a dividend." unless result[:pays_dividend]

          JSON.generate(result)
        rescue StandardError => e
          fallback_dividends(symbol, e)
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
