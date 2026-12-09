# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockInfo < RubyLLM::Tool
        include YahooFinance
        include FmpFallback

        description "Get comprehensive company information for a stock: business description, " \
                    "sector, industry, country, employees, website, and key financial metrics " \
                    "(revenue growth, margins, ROE, debt/equity, current ratio)."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"

        # With an FMP key this tool still answers while Yahoo is rate-limiting.
        def self.failure_source = FmpFallback.available? ? "Stock Info" : "Yahoo Finance"

        # rubocop:disable-next Metrics/AbcSize -- data-extraction method; score reflects field count, not logical complexity (see Rakefile FLOG_EXCEPTIONS)
        def execute(symbol:)
          symbol  = symbol.upcase.strip
          data    = quote_summary(symbol, %w[summaryProfile assetProfile financialData])

          profile    = data["summaryProfile"] || data["assetProfile"] || {}
          financials = data["financialData"]  || {}

          result = {
            symbol: symbol,
            sector: profile["sector"],
            industry: profile["industry"],
            country: profile["country"],
            city: profile["city"],
            state: profile["state"],
            website: profile["website"],
            full_time_employees: profile["fullTimeEmployees"],
            business_summary: profile["longBusinessSummary"],
            revenue_growth: fmt_pct(raw_value(financials, "revenueGrowth")),
            earnings_growth: fmt_pct(raw_value(financials, "earningsGrowth")),
            gross_margins: fmt_pct(raw_value(financials, "grossMargins")),
            ebitda_margins: fmt_pct(raw_value(financials, "ebitdaMargins")),
            operating_margins: fmt_pct(raw_value(financials, "operatingMargins")),
            profit_margins: fmt_pct(raw_value(financials, "profitMargins")),
            return_on_assets: fmt_pct(raw_value(financials, "returnOnAssets")),
            return_on_equity: fmt_pct(raw_value(financials, "returnOnEquity")),
            debt_to_equity: raw_value(financials, "debtToEquity")&.round(2),
            current_ratio: raw_value(financials, "currentRatio")&.round(2),
            quick_ratio: raw_value(financials, "quickRatio")&.round(2),
            total_cash: format_large_number(raw_value(financials, "totalCash")),
            total_debt: format_large_number(raw_value(financials, "totalDebt")),
            free_cashflow: format_large_number(raw_value(financials, "freeCashflow"))
          }.compact

          JSON.generate(result)
        rescue StandardError => e
          fallback_info(symbol, e)
        end

        # Company profile from FMP after Yahoo failed, as JSON, or an error string.
        def fallback_info(symbol, yahoo_error)
          message = "Error fetching company info for #{symbol}: #{yahoo_error.message}"
          return message unless FmpFallback.available?

          JSON.generate({ symbol: symbol, source: FmpFallback::SOURCE, **fmp_company(symbol) })
        rescue StandardError => e
          "#{message}; FMP fallback also failed: #{e.message}"
        end

        private

        def fmt_pct(val)
          val ? "#{(val.to_f * 100).round(2)}%" : nil
        end
      end
    end
  end
end
