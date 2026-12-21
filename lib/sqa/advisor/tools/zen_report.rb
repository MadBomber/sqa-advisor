# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # Turns WallStreetZen page props (as SQA::WallStreetZen normalizes
      # them) into the compact sections the WallStreetZen tool reports.
      # Ratios stay fractions as the site gives them (0.34 for 34%).
      module ZenReport
        # Output key => overview insight key.
        VALUATION = {
          price: :price, fair_value: :fair_value, below_fair_value: :below_fair_value,
          pe: :price_earnings_ratio, forward_pe: :forward_price_earnings_ratio, peg: :price_earnings_to_growth,
          price_to_book: :price_to_book_value, price_to_sales: :price_sales_ratio,
          industry_pe: :industry_price_earnings_ratio, market_pe: :market_price_earnings_ratio,
          high_52w: :price52_week_high, low_52w: :price52_week_low
        }.freeze

        # Output key => forecast insight key.
        CONSENSUS = {
          consensus: :consensus, ratings: :rating_count, strong_buys: :rating_strong_buys, buys: :rating_buys,
          holds: :rating_holds, sells: :rating_sells, strong_sells: :rating_strong_sells,
          target_price_mean: :target_price, target_price_high: :target_price_high,
          target_price_low: :target_price_low, target_prices: :target_price_count,
          target_upside: :target_price_mean_percentage_difference
        }.freeze

        # Output key => forecast insight key.
        GROWTH = {
          earnings_growth: :forecast_earnings_growth_rate, industry_earnings_growth: :industry_forecast_earnings_growth_rate,
          market_earnings_growth: :market_forecast_earnings_growth_rate, revenue_growth: :forecast_revenue_growth_rate,
          industry_revenue_growth: :industry_forecast_revenue_growth_rate,
          market_revenue_growth: :market_forecast_revenue_growth_rate,
          return_on_equity: :forecast_return_on_equity, savings_rate: :savings_rate
        }.freeze

        # Output key => ownership insight key.
        OWNERSHIP = {
          insider_share: :insider_shares_percentage, institutional_share: :institutional_shares_percentage,
          public_share: :general_shares_percentage, net_insider_shares: :net_insider_shares
        }.freeze

        # Output key => analyst ranking key.
        TRACK_RECORD = {
          rank: :ranking, percentile: :percentile, ratings: :rating_count, wins: :win_count, losses: :loss_count,
          win_rate: :win_rate, average_return: :avg_return, sharpe: :sharpe
        }.freeze

        SHAREHOLDER = %i[display_name shareholder_type shares value percentage_of_total].freeze
        SHAREHOLDERS = 10

        module_function

        # The Zen Rating, valuation against WallStreetZen's fair value, recent
        # price change and coming dates, from the overview page.
        #
        # @param overview [Hash] overview props
        # @return [Hash]
        def rating(overview)
          insight = overview[:insight].to_h
          { zen_rating: insight.slice(*::SQA::WallStreetZen::Catalog::ZEN_RATING),
            valuation: valuation(insight), price_change: rounded(overview[:recent_price].to_h),
            industry: overview.dig(:company, :industry_name),
            next_earnings_date: present(overview[:next_earnings_announcement_date]),
            next_dividend_date: present(overview[:next_dividend_date]) }.compact
        end

        # @param insight [Hash] overview insight
        # @return [Hash] VALUATION figures plus fair_value_upside (fair value / price - 1)
        def valuation(insight)
          figures = pick(insight, VALUATION)
          price, fair = figures.values_at(:price, :fair_value)
          figures.merge(fair_value_upside: price&.positive? && fair ? ((fair / price) - 1).round(4) : nil).compact
        end

        # The consensus and the newest ratings, from the forecast page.
        #
        # @param forecast [Hash] forecast props
        # @param ratings [Array<Hash>] the analyst ratings to list, newest first
        # @return [Hash]
        def analysts(forecast, ratings)
          { consensus: pick(forecast[:insight].to_h, CONSENSUS), recent_ratings: ratings.map { analyst_rating(it) } }
        end

        # @param entry [Hash] one of the forecast page's analyst ratings
        # @return [Hash] signed out, the newest few are locked: no firm or analyst
        def analyst_rating(entry)
          { date: entry[:timestamp]&.to_date, firm: entry[:firm_name], analyst: entry[:analyst_name],
            action: entry[:action_rating], rating: entry[:rating_text] || entry[:consensus],
            price_target: entry[:price_target], price_target_prior: entry[:price_target_prior],
            analyst_percentile: entry[:analyst_percentile], locked: entry[:locked] || nil }.compact
        end

        # @param analyst [Hash] an analyst page's props
        # @return [Hash] how the analyst's past calls have done, ranked among total_ranked
        def track_record(analyst)
          { analyst: analyst.dig(:analyst, :name), **pick(analyst[:analyst_ranking].to_h, TRACK_RECORD),
            total_ranked: analyst[:total_ranked_analysts] }.compact
        end

        # Consensus EPS and revenue forecasts and growth against industry and market.
        #
        # @param forecast [Hash] forecast props
        # @return [Hash]
        def forecast(forecast)
          { earnings_per_share: Array(forecast[:forecasted_earnings]).map { period(it, :earnings_per_share) },
            revenue_millions: Array(forecast[:forecasted_revenue]).map { period(it, :sales) },
            growth: pick(forecast[:insight].to_h, GROWTH) }
        end

        # @param row [Hash] one forecast period
        # @param prefix [Symbol] :earnings_per_share or :sales
        # @return [Hash]
        def period(row, prefix)
          { fiscal_year: row[:period_fiscal_year], period_end: row[:period_end_date],
            mean: row[:"#{prefix}_mean"], high: row[:"#{prefix}_high"], low: row[:"#{prefix}_low"],
            analysts: row[:"#{prefix}_count"], revised: row[:last_revised_at] }.compact
        end

        # The ownership split and the largest holders.
        #
        # @param ownership [Hash] ownership props
        # @return [Hash]
        def ownership(ownership)
          { **pick(ownership[:insight].to_h, OWNERSHIP),
            top_shareholders: Array(ownership[:top_shareholders]).first(SHAREHOLDERS).map { it.slice(*SHAREHOLDER) } }
        end

        # @param source [Hash]
        # @param table [Hash{Symbol => Symbol}] output key => source key
        # @return [Hash] the present values, Floats rounded to 4 places
        def pick(source, table) = rounded(table.transform_values { source[it] }.compact)

        # @param hash [Hash]
        # @return [Hash] its Float values rounded to 4 places
        def rounded(hash) = hash.transform_values { it.is_a?(Float) ? it.round(4) : it }

        # @param value [Object]
        # @return [Object, nil] nil for a blank String
        def present(value) = value.to_s.empty? ? nil : value
      end
    end
  end
end
