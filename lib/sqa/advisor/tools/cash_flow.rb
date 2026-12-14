# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class CashFlow < RubyLLM::Tool
        include YahooFinance

        description "Get annual cash flow statement history for a stock: operating, investing, " \
                    "and financing cash flows, capital expenditures, " \
                    "and free cash flow for the last 4 years."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"

        # Output key => Yahoo key, before and after free_cash_flow in each row.
        FLOW_FIELDS = {
          period: ["endDate", :date], operating_cash_flow: ["totalCashFromOperatingActivities", :large],
          investing_cash_flow: ["totalCashflowsFromInvestingActivities", :large],
          financing_cash_flow: ["totalCashFromFinancingActivities", :large],
          capital_expenditures: ["capitalExpenditures", :large]
        }.freeze
        OTHER_FIELDS = {
          depreciation_amortization: ["depreciation", :large], change_in_cash: ["changeInCash", :large],
          dividends_paid: ["dividendsPaid", :large], stock_repurchases: ["repurchaseOfStock", :large]
        }.freeze

        def execute(symbol:)
          symbol     = symbol.upcase.strip
          data       = quote_summary(symbol, ["cashflowStatementHistory"])
          statements = data.dig("cashflowStatementHistory", "cashflowStatements") || []

          JSON.generate({ symbol: symbol, cash_flow_statements: statements.map { cash_flow_row(it) } })
        rescue StandardError => e
          "Error fetching cash flow for #{symbol}: #{e.message}"
        end

        # One year's cash flows, formatted.
        #
        # @param statement [Hash] a cashflowStatements entry
        # @return [Hash]
        def cash_flow_row(statement)
          { **fields(statement, FLOW_FIELDS),
            free_cash_flow: format_large_number(free_cash_flow(statement)),
            **fields(statement, OTHER_FIELDS) }
        end

        # Operating cash flow plus capital expenditures (negative in Yahoo data),
        # or nil when either is missing.
        #
        # @param statement [Hash] a cashflowStatements entry
        # @return [Float, nil]
        def free_cash_flow(statement)
          op_cf = raw_value(statement, "totalCashFromOperatingActivities")
          capex = raw_value(statement, "capitalExpenditures")
          op_cf && capex ? op_cf.to_f + capex.to_f : nil
        end
      end
    end
  end
end
