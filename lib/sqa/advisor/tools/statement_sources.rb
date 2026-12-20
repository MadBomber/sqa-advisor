# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # The fallback chain shared by IncomeStatement, BalanceSheet and CashFlow:
      # Yahoo Finance, then SEC EDGAR (free, no quota; needs SEC_USER_AGENT),
      # then Alpha Vantage (25 requests a day), then FMP (about 250 a day).
      #
      # EDGAR and FMP statements come through sqa-fv, as SQA::FV::Financials
      # with canonical Period fields, cached under ~/.cache/sqa-fv: one fetch
      # serves all three statement tools and the FairValue tool.
      module StatementSources
        include SourceChain
        include AlphaVantageSource

        YEARS = 4

        EDGAR = "SEC EDGAR"
        FMP   = "Financial Modeling Prep"

        # What one statement tool asks for: the data's name, the answer's key,
        # the Period fields and the Alpha Vantage function and fields it reads.
        Statement = Data.define(:what, :key, :period_fields, :av_function, :av_fields)

        # @param symbol [String]
        # @param statement [Statement]
        # @return [String] JSON from the first source that answered, or an error string
        def statement_answer(symbol, statement)
          key = statement.key
          first_answer(statement.what, symbol, [
                         ["Yahoo Finance", -> { { key => SourceChain.present!(yahoo_rows(symbol)) } }],
                         [EDGAR, -> { { key => period_rows(symbol, :edgar, statement.period_fields) } }],
                         [AlphaVantageSource::NAME, -> { { key => av_rows(symbol, statement) } }],
                         [FMP, -> { { key => period_rows(symbol, :fmp, statement.period_fields) } }]
                       ])
        end

        # The newest fiscal years from sqa-fv, one row each.
        #
        # @param source [Symbol] :edgar or :fmp
        # @param table [Hash] output key => [Period field, format]
        # @return [Array<Hash>]
        def period_rows(symbol, source, table)
          periods = financials(symbol, source).periods.first(YEARS)
          SourceChain.present!(periods).map { |period| { period: period.end_date&.iso8601, **fields(period_values(period), table) } }
        end

        # @return [Hash] one Period's values for #fields; a tool adds or changes some
        def period_values(period) = period.to_h

        # @param statement [Statement]
        # @return [Array<Hash>] one row per Alpha Vantage annual report
        def av_rows(symbol, statement)
          av_annual_reports(statement.av_function, symbol, years: YEARS).map do |report|
            { period: report["fiscalDateEnding"], **fields(av_values(report), statement.av_fields) }
          end
        end

        # @return [Hash] one Alpha Vantage report's values for #fields; a tool adds or changes some
        def av_values(report) = report

        # sqa-fv's statements for a ticker, from its cache when fresh.
        #
        # @param source [Symbol] :edgar or :fmp
        # @param cache [SQA::FV::Sources::Cache]
        # @return [SQA::FV::Financials]
        # @raise [SQA::FV::Error]
        def financials(symbol, source, cache: SQA::FV::Sources::Cache.new)
          StatementSources.financials(symbol, source, cache)
        end

        # @see #financials
        def self.financials(symbol, source, cache)
          cache.read(symbol, source: source) ||
            SQA::FV::Sources.statements(source).fetch(symbol).tap { cache.write(it, source: source) }
        end
      end
    end
  end
end
