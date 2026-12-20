# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockInfo < RubyLLM::Tool
        include YahooFinance
        include FmpFallback
        include StatementSources
        include FinvizSource

        description "Get comprehensive company information for a stock: business description, " \
                    "sector, industry, country, employees, website, and key financial metrics " \
                    "(revenue growth, margins, ROE, debt/equity, current ratio; market cap, P/E, EPS " \
                    "and beta when the source has them). Tries Yahoo Finance, then Finviz, Alpha Vantage, FMP " \
                    "and last SEC EDGAR filings (no description; metrics computed from the latest " \
                    "statements); the answer's source says which one answered."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"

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

        # Output key => Alpha Vantage OVERVIEW field.
        AV_FIELDS = {
          name: "Name", exchange: "Exchange", sector: "Sector", industry: "Industry", country: "Country",
          website: "OfficialSite", business_summary: "Description", market_cap: ["MarketCapitalization", :large],
          shares_outstanding: ["SharesOutstanding", :large], pe_ratio_ttm: "TrailingPE", forward_pe: "ForwardPE",
          eps_ttm: "DilutedEPSTTM", beta: "Beta", price_to_book: "PriceToBookRatio",
          price_to_sales: "PriceToSalesRatioTTM", revenue_ttm: ["RevenueTTM", :large],
          revenue_growth: ["QuarterlyRevenueGrowthYOY", :percent],
          earnings_growth: ["QuarterlyEarningsGrowthYOY", :percent], profit_margins: ["ProfitMargin", :percent],
          operating_margins: ["OperatingMarginTTM", :percent], return_on_assets: ["ReturnOnAssetsTTM", :percent],
          return_on_equity: ["ReturnOnEquityTTM", :percent], week_52_high: "52WeekHigh", week_52_low: "52WeekLow"
        }.freeze

        # Output key => Finviz snapshot key.
        FINVIZ_FIELDS = {
          market_cap: :market_cap, enterprise_value: :enterprise_value, employees: :employees,
          pe_ratio_ttm: :p_e, forward_pe: :forward_p_e, peg: :peg, eps_ttm: :eps_ttm, beta: :beta,
          price_to_book: :p_b, price_to_sales: :p_s, price_to_free_cash_flow: :p_fcf, ev_to_ebitda: :ev_ebitda,
          revenue_ttm: :sales, net_income_ttm: :income, revenue_growth_yoy: :sales_y_y_ttm,
          earnings_growth_yoy: :eps_y_y_ttm, gross_margins: :gross_margin, operating_margins: :oper_margin,
          profit_margins: :profit_margin, return_on_assets: :roa, return_on_equity: :roe,
          return_on_invested_capital: :roic, debt_to_equity_ratio: :debt_eq, current_ratio: :current_ratio,
          quick_ratio: :quick_ratio, shares_outstanding: :shs_outstand, week_52_high: :high_52w,
          week_52_low: :low_52w, next_earnings: :earnings, index_membership: :index
        }.freeze

        # Output key => value computed from the latest EDGAR period (see #edgar_values).
        EDGAR_FIELDS = {
          sector: :sector, industry: :industry, statements_period: :label, revenue: %i[revenue large],
          gross_margins: %i[gross_margin percent], operating_margins: %i[operating_margin percent],
          profit_margins: %i[net_margin percent], return_on_equity: %i[return_on_equity percent],
          debt_to_equity_ratio: %i[debt_to_equity round_2], current_ratio: %i[current_ratio round_2],
          total_cash: %i[cash large], total_debt: %i[total_debt large], free_cashflow: %i[free_cash_flow large],
          shares_outstanding: %i[shares large]
        }.freeze

        def execute(symbol:)
          symbol = symbol.upcase.strip
          first_answer("company info", symbol, [
                         ["Yahoo Finance", -> { SourceChain.present!(yahoo_info(symbol)) }],
                         [FinvizSource::NAME, -> { StockInfo.finviz_info(finviz_quote(symbol)) }],
                         [AlphaVantageSource::NAME, -> { SourceChain.present!(fields(av_overview(symbol), AV_FIELDS)) }],
                         [StatementSources::FMP, -> { fmp_company(symbol) }],
                         [StatementSources::EDGAR, -> { fields(StockInfo.edgar_values(financials(symbol, :edgar)), EDGAR_FIELDS) }]
                       ])
        end

        # @return [Hash] Yahoo's profile and financial figures, formatted
        def yahoo_info(symbol)
          data    = quote_summary(symbol, %w[summaryProfile assetProfile financialData])
          profile = data["summaryProfile"] || data["assetProfile"]
          { **fields(profile, PROFILE_FIELDS), **fields(data["financialData"], FINANCIAL_FIELDS) }
        end

        # @param quote [SQA::Finviz::Quote]
        # @return [Hash] profile and snapshot figures as Finviz shows them
        def self.finviz_info(quote)
          { name: quote.company, **quote.categories.slice(:sector, :industry, :country, :exchange),
            business_summary: quote.description, **FinvizSource.figures(quote, FINVIZ_FIELDS) }.compact
        end

        # The latest statements' figures, with the ratios worked out.
        #
        # @param fin [SQA::FV::Financials]
        # @return [Hash]
        def self.edgar_values(fin)
          latest = fin.current or raise "EDGAR has no statements for #{fin.ticker}"
          equity = latest.total_equity
          { **latest.to_h, sector: fin.sector, industry: fin.industry, label: latest.label,
            gross_margin: latest.margin(:gross), operating_margin: latest.margin(:operating),
            net_margin: latest.margin(:net), return_on_equity: SQA::FV::Num.div(latest.net_income, equity),
            debt_to_equity: SQA::FV::Num.div(latest.total_debt, equity), current_ratio: latest.current_ratio,
            total_debt: latest.total_debt, free_cash_flow: latest.free_cash_flow,
            shares: fin.market&.shares_outstanding || latest.shares_outstanding }
        end
      end
    end
  end
end
