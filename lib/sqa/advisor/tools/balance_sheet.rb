# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class BalanceSheet < RubyLLM::Tool
        include YahooFinance

        description "Get annual balance sheet history for a stock: total assets, liabilities, " \
                    "stockholder equity, cash, short/long-term debt, and goodwill for the last 4 years."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"

        STATEMENT_FIELDS = {
          period: ["endDate", :date], total_assets: ["totalAssets", :large], total_liabilities: ["totalLiab", :large],
          stockholder_equity: ["totalStockholderEquity", :large], cash_and_equivalents: ["cash", :large],
          short_term_investments: ["shortTermInvestments", :large], net_receivables: ["netReceivables", :large],
          inventory: ["inventory", :large], long_term_debt: ["longTermDebt", :large],
          short_long_term_debt: ["shortLongTermDebt", :large], goodwill: ["goodWill", :large],
          intangible_assets: ["intangibleAssets", :large], retained_earnings: ["retainedEarnings", :large],
          book_value_per_share: ["bookValuePerShare", :round_2]
        }.freeze

        def execute(symbol:)
          symbol     = symbol.upcase.strip
          data       = quote_summary(symbol, ["balanceSheetHistory"])
          statements = data.dig("balanceSheetHistory", "balanceSheetStatements") || []

          JSON.generate({ symbol: symbol, balance_sheets: statements.map { fields(it, STATEMENT_FIELDS) } })
        rescue StandardError => e
          "Error fetching balance sheet for #{symbol}: #{e.message}"
        end
      end
    end
  end
end
