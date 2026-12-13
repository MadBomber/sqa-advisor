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

        PROFILE_FIELDS = {
          sector: "sector", industry: "industry", country: "country", city: "city", state: "state",
          website: "website", full_time_employees: "fullTimeEmployees", business_summary: "longBusinessSummary"
        }.freeze

        FINANCIAL_FIELDS = {
          revenue_growth: ["revenueGrowth", :percent], earnings_growth: ["earningsGrowth", :percent],
          gross_margins: ["grossMargins", :percent], ebitda_margins: ["ebitdaMargins", :percent],
          operating_margins: ["operatingMargins", :percent], profit_margins: ["profitMargins", :percent],
          return_on_assets: ["returnOnAssets", :percent], return_on_equity: ["returnOnEquity", :percent],
          debt_to_equity: ["debtToEquity", :round_2], current_ratio: ["currentRatio", :round_2],
          quick_ratio: ["quickRatio", :round_2], total_cash: ["totalCash", :large],
          total_debt: ["totalDebt", :large], free_cashflow: ["freeCashflow", :large]
        }.freeze

        def execute(symbol:)
          symbol  = symbol.upcase.strip
          data    = quote_summary(symbol, %w[summaryProfile assetProfile financialData])

          profile = data["summaryProfile"] || data["assetProfile"]

          JSON.generate({ symbol: symbol, **fields(profile, PROFILE_FIELDS),
                          **fields(data["financialData"], FINANCIAL_FIELDS) })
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
      end
    end
  end
end
