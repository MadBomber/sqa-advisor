# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class BalanceSheet < RubyLLM::Tool
        include YahooFinance
        include StatementSources

        description "Get annual balance sheet history for a stock: total assets, liabilities, " \
                    "stockholder equity, cash, short/long-term debt, and goodwill for the last 4 years. " \
                    "Tries Yahoo Finance, then SEC EDGAR filings, Alpha Vantage and FMP; the answer's " \
                    "source says which one answered."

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

        STATEMENT = Statement.new(
          what: "balance sheet", key: :balance_sheets,
          period_fields: {
            total_assets: %i[total_assets large], total_liabilities: %i[total_liabilities large],
            stockholder_equity: %i[total_equity large], cash_and_equivalents: %i[cash large],
            short_term_investments: %i[short_term_investments large], net_receivables: %i[receivables large],
            inventory: %i[inventory large], long_term_debt: %i[long_term_debt large],
            short_long_term_debt: %i[short_term_debt large], retained_earnings: %i[retained_earnings large],
            shares_outstanding: %i[shares_outstanding large]
          }.freeze,
          av_function: :balance_sheet,
          av_fields: {
            total_assets: ["totalAssets", :large], total_liabilities: ["totalLiabilities", :large],
            stockholder_equity: ["totalShareholderEquity", :large],
            cash_and_equivalents: ["cashAndCashEquivalentsAtCarryingValue", :large],
            short_term_investments: ["shortTermInvestments", :large], net_receivables: ["currentNetReceivables", :large],
            inventory: ["inventory", :large], long_term_debt: ["longTermDebt", :large],
            short_long_term_debt: ["shortTermDebt", :large], goodwill: ["goodwill", :large],
            intangible_assets: ["intangibleAssets", :large], retained_earnings: ["retainedEarnings", :large],
            shares_outstanding: ["commonStockSharesOutstanding", :large]
          }.freeze
        )

        def execute(symbol:)
          statement_answer(symbol.upcase.strip, STATEMENT)
        end

        # @return [Array<Hash>] Yahoo's annual balance sheets, formatted
        def yahoo_rows(symbol)
          data = quote_summary(symbol, ["balanceSheetHistory"])
          (data.dig("balanceSheetHistory", "balanceSheetStatements") || []).map { fields(it, STATEMENT_FIELDS) }
        end
      end
    end
  end
end
