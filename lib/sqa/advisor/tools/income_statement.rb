# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class IncomeStatement < RubyLLM::Tool
        include YahooFinance
        include StatementSources

        description "Get annual income statement history for a stock: revenue, gross profit, " \
                    "operating income, net income, EBITDA, and R&D expenses for the last 4 years. " \
                    "Tries Yahoo Finance, then SEC EDGAR filings, Alpha Vantage and FMP; the answer's " \
                    "source says which one answered."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"

        YAHOO_FIELDS = {
          period: ["endDate", :date], total_revenue: ["totalRevenue", :large],
          cost_of_revenue: ["costOfRevenue", :large], gross_profit: ["grossProfit", :large],
          research_development: ["researchDevelopment", :large],
          selling_general_admin: ["sellingGeneralAdministrative", :large],
          operating_income: ["operatingIncome", :large], ebitda: ["ebitda", :large],
          net_income: ["netIncome", :large], eps_basic: ["basicEps", :round_2], eps_diluted: ["dilutedEps", :round_2]
        }.freeze

        STATEMENT = Statement.new(
          what: "income statement", key: :income_statements,
          period_fields: {
            total_revenue: %i[revenue large], cost_of_revenue: %i[cost_of_revenue large],
            gross_profit: %i[gross_profit large], selling_general_admin: %i[sga large],
            operating_income: %i[ebit large], ebitda: %i[ebitda large], net_income: %i[net_income large],
            eps_diluted: %i[eps_diluted round_2]
          }.freeze,
          av_function: :income_statement,
          av_fields: {
            total_revenue: ["totalRevenue", :large], cost_of_revenue: ["costOfRevenue", :large],
            gross_profit: ["grossProfit", :large], research_development: ["researchAndDevelopment", :large],
            selling_general_admin: ["sellingGeneralAndAdministrative", :large],
            operating_income: ["operatingIncome", :large], ebitda: ["ebitda", :large], net_income: ["netIncome", :large]
          }.freeze
        )

        def execute(symbol:)
          statement_answer(symbol.upcase.strip, STATEMENT)
        end

        # @return [Array<Hash>] Yahoo's annual income statements, formatted
        def yahoo_rows(symbol)
          data = quote_summary(symbol, ["incomeStatementHistory"])
          (data.dig("incomeStatementHistory", "incomeStatementHistory") || []).map { fields(it, YAHOO_FIELDS) }
        end
      end
    end
  end
end
