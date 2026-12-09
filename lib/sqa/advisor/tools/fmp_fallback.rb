# frozen_string_literal: true

require "date"

module SQA
  module Advisor
    module Tools
      # Fundamentals from Financial Modeling Prep, through sqa's SQA::FMP
      # client, for tools whose primary source is Yahoo. Used only after Yahoo
      # fails, and only when FMP_API_KEY is set; FMP's free tier is about 250
      # calls a day and does not cover every symbol.
      module FmpFallback
        SOURCE = "Financial Modeling Prep (fallback; Yahoo Finance unavailable)"

        # FMP field => output key. Fields FMP does not return are left out.
        PROFILE_FIELDS = {
          "companyName" => :name, "exchange" => :exchange, "sector" => :sector, "industry" => :industry,
          "country" => :country, "website" => :website, "ceo" => :ceo,
          "fullTimeEmployees" => :full_time_employees, "description" => :business_summary,
          "marketCap" => :market_cap, "beta" => :beta, "range" => :week_52_range, "lastDividend" => :last_dividend
        }.freeze

        RATIO_FIELDS = {
          "priceToEarningsRatioTTM" => :pe_ratio_ttm, "priceToBookRatioTTM" => :price_to_book,
          "priceToSalesRatioTTM" => :price_to_sales, "netIncomePerShareTTM" => :eps_ttm,
          "grossProfitMarginTTM" => :gross_margins, "operatingProfitMarginTTM" => :operating_margins,
          "netProfitMarginTTM" => :profit_margins, "debtToEquityRatioTTM" => :debt_to_equity,
          "currentRatioTTM" => :current_ratio, "quickRatioTTM" => :quick_ratio
        }.freeze

        # @param env [#[]] injectable for tests
        def self.available?(env = ENV)
          !env["FMP_API_KEY"].to_s.empty?
        end

        # Company profile plus TTM ratios.
        #
        # @param symbol [String]
        # @return [Hash]
        def fmp_company(symbol)
          profile = SQA::FMP.profile(symbol)
          raise "FMP has no profile for #{symbol}" if profile.empty?

          pick(profile, PROFILE_FIELDS).merge(pick(SQA::FMP.ratios(symbol), RATIO_FIELDS))
        end

        # Dividend summary from FMP's payment history.
        #
        # @param symbol [String]
        # @param today [Date] injectable for tests
        # @return [Hash]
        def fmp_dividends(symbol, today: Date.today)
          payments = SQA::FMP.dividends(symbol)
          return { pays_dividend: false, note: "FMP lists no dividend payments for #{symbol}." } if payments.empty?

          dividend_summary(payments, today)
        end

        # @param payments [Array<Hash>] oldest-first FMP dividend records
        # @param today [Date]
        # @return [Hash]
        def dividend_summary(payments, today)
          last_year = payments.select { |pay| Date.parse(pay["date"].to_s) > today << 12 }
          { pays_dividend: last_year.any?,
            dividends_last_12_months: last_year.sum { |pay| pay["dividend"].to_f }.round(4),
            payments_last_12_months: last_year.size, **latest_payment(payments.last),
            recent_payments: payments.last(8).map { pay_brief(it) } }.compact
        end

        # @param payment [Hash] one FMP dividend record
        def latest_payment(payment)
          { frequency: payment["frequency"], last_ex_dividend_date: payment["date"],
            last_payment_date: payment["payment_date"], last_dividend_value: payment["dividend"] }
        end

        private

        def pay_brief(payment)
          { ex_date: payment["date"], amount: payment["dividend"] }
        end

        def pick(record, fields)
          fields.each_with_object({}) do |(from, to), out|
            value = record[from]
            out[to] = value.is_a?(Float) ? value.round(4) : value unless value.nil?
          end
        end
      end
    end
  end
end
