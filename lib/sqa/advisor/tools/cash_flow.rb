# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class CashFlow < RubyLLM::Tool
        include YahooFinance
        include StatementSources

        description "Get annual cash flow statement history for a stock: operating, investing, " \
                    "and financing cash flows, capital expenditures, " \
                    "and free cash flow for the last 4 years. Tries Yahoo Finance, then SEC EDGAR " \
                    "filings, Alpha Vantage and FMP; the answer's source says which one answered. " \
                    "Outflows (capital expenditures, dividends) are negative."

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

        STATEMENT = Statement.new(
          what: "cash flow", key: :cash_flow_statements,
          period_fields: {
            operating_cash_flow: %i[operating_cash_flow large], capital_expenditures: %i[capex large],
            free_cash_flow: %i[free_cash_flow large], depreciation_amortization: %i[depreciation large],
            dividends_paid: %i[dividends_paid large]
          }.freeze,
          av_function: :cash_flow,
          av_fields: {
            operating_cash_flow: ["operatingCashflow", :large], investing_cash_flow: ["cashflowFromInvestment", :large],
            financing_cash_flow: ["cashflowFromFinancing", :large],
            capital_expenditures: ["capitalExpenditures", :large], free_cash_flow: ["freeCashFlow", :large],
            depreciation_amortization: ["depreciationDepletionAndAmortization", :large],
            change_in_cash: ["changeInCashAndCashEquivalents", :large], dividends_paid: ["dividendPayout", :large],
            stock_repurchases: ["paymentsForRepurchaseOfCommonStock", :large]
          }.freeze
        )

        def execute(symbol:)
          statement_answer(symbol.upcase.strip, STATEMENT)
        end

        # @return [Array<Hash>] Yahoo's annual cash flow statements, formatted
        def yahoo_rows(symbol)
          data = quote_summary(symbol, ["cashflowStatementHistory"])
          (data.dig("cashflowStatementHistory", "cashflowStatements") || []).map { cash_flow_row(it) }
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

        # sqa-fv keeps outflows positive; shown negative here, as Yahoo has them.
        def period_values(period)
          period.to_h.merge(capex: CashFlow.outflow(period.capex), dividends_paid: CashFlow.outflow(period.dividends_paid),
                            free_cash_flow: period.free_cash_flow)
        end

        # Alpha Vantage reports outflows positive too, and no free cash flow.
        def av_values(report)
          capex = report["capitalExpenditures"]
          cash  = report["operatingCashflow"]
          report.merge("capitalExpenditures" => CashFlow.outflow(capex),
                       "dividendPayout" => CashFlow.outflow(report["dividendPayout"]),
                       "paymentsForRepurchaseOfCommonStock" => CashFlow.outflow(report["paymentsForRepurchaseOfCommonStock"]),
                       "freeCashFlow" => cash.is_a?(Float) && capex.is_a?(Float) ? cash - capex : nil)
        end

        # @param amount [Numeric, nil] an outflow reported as a positive number
        # @return [Numeric, nil] the same amount, negative
        def self.outflow(amount) = amount.is_a?(Numeric) ? -amount.abs : nil
      end
    end
  end
end
