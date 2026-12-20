# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockDividends < RubyLLM::Tool
        include YahooFinance
        include FmpFallback
        include StatementSources
        include FinvizSource

        description "Get dividend information for a stock: annual dividend rate, yield, payout ratio, " \
                    "5-year average yield, ex-dividend date, and last dividend amount. Tries Yahoo " \
                    "Finance, then Finviz, Alpha Vantage, FMP and last SEC EDGAR filings (dividends per share " \
                    "by fiscal year); the answer's source says which one answered."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, JNJ, KO)"

        DETAIL_FIELDS = {
          annual_dividend_rate: ["dividendRate", :round_4], dividend_yield: ["dividendYield", :percent],
          payout_ratio: ["payoutRatio", :percent], five_year_avg_yield: ["fiveYearAvgDividendYield", :points],
          ex_dividend_date: ["exDividendDate", :date]
        }.freeze
        STATS_FIELDS = {
          last_dividend_date: ["lastDividendDate", :date], last_dividend_value: ["lastDividendValue", :round_4],
          last_split_date: ["lastSplitDate", :date], last_split_factor: "lastSplitFactor"
        }.freeze
        AV_FIELDS = {
          annual_dividend_rate: ["DividendPerShare", :round_4], dividend_yield: ["DividendYield", :percent],
          ex_dividend_date: "ExDividendDate", last_payment_date: "DividendDate"
        }.freeze
        FINVIZ_FIELDS = {
          dividend_ttm_and_yield: :dividend_ttm, dividend_estimate_and_yield: :dividend_est,
          ex_dividend_date: :dividend_ex_date, payout_ratio: :payout, dividend_growth_3y_5y: :dividend_gr_3_5y
        }.freeze
        EDGAR_FIELDS = {
          dividends_per_share: %i[dividends_per_share round_4], dividends_paid: %i[dividends_paid large]
        }.freeze
        NO_DIVIDEND = "This company does not currently pay a dividend."
        # The note each answer carries, by whether a dividend is paid.
        NOTES = { true => {}.freeze, false => { note: NO_DIVIDEND }.freeze }.freeze

        def execute(symbol:)
          symbol = symbol.upcase.strip
          first_answer("dividend info", symbol, [
                         ["Yahoo Finance", -> { dividend_info(quote_summary(symbol, %w[summaryDetail defaultKeyStatistics])) }],
                         [FinvizSource::NAME, -> { finviz_dividends(finviz_quote(symbol)) }],
                         [AlphaVantageSource::NAME, -> { av_dividends(av_overview(symbol)) }],
                         [StatementSources::FMP, -> { fmp_dividends(symbol) }],
                         [StatementSources::EDGAR, -> { edgar_dividends(financials(symbol, :edgar)) }]
                       ])
        end

        # The tool's output for a Yahoo quoteSummary answer.
        #
        # @param data [Hash] the summaryDetail and defaultKeyStatistics modules
        # @return [Hash]
        # @raise [RuntimeError] when Yahoo sent neither module
        def dividend_info(data)
          detail = data["summaryDetail"]
          raise "returned no data" unless detail || data["defaultKeyStatistics"]

          with_note(raw_value(detail, "dividendRate").to_f.positive?,
                    **fields(detail, DETAIL_FIELDS), **fields(data["defaultKeyStatistics"], STATS_FIELDS))
        end

        # @param overview [Hash] Alpha Vantage OVERVIEW, numbers parsed
        # @return [Hash]
        def av_dividends(overview)
          SourceChain.present!(overview)
          with_note(overview["DividendPerShare"].to_f.positive?, **fields(overview, AV_FIELDS))
        end

        # @param quote [SQA::Finviz::Quote]
        # @return [Hash] Finviz's dividend figures ("1.07 (0.32%)": amount and yield)
        def finviz_dividends(quote)
          figures = FinvizSource.figures(quote, FINVIZ_FIELDS)
          with_note(figures.key?(:dividend_ttm_and_yield), **figures)
        end

        # Dividends per share and paid, by fiscal year, from the 10-K filings.
        #
        # @param fin [SQA::FV::Financials]
        # @return [Hash]
        def edgar_dividends(fin)
          years = SourceChain.present!(fin.periods.first(StatementSources::YEARS))
          with_note(years.first.dividends_per_share.to_f.positive?,
                    by_fiscal_year: years.map { { fiscal_year: it.fiscal_year, **fields(it.to_h, EDGAR_FIELDS) } })
        end

        # @param pays [Boolean] whether a dividend is being paid
        # @param data [Hash] the rest of the answer
        # @return [Hash]
        def with_note(pays, **data)
          { pays_dividend: pays, **data, **NOTES.fetch(pays) }
        end
      end
    end
  end
end
