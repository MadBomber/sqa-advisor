# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # WallStreetZen's view of a stock, through sqa's SQA::WallStreetZen:
      # its Zen Rating and fair value, the analyst consensus and the newest
      # ratings with each analyst's track record, consensus EPS and revenue
      # forecasts, and the largest shareholders. Free, no key; each page is
      # fetched at most once an hour.
      class WallStreetZen < RubyLLM::Tool
        SECTIONS = %w[rating analysts forecast ownership].freeze
        DEFAULT  = %w[rating analysts forecast].freeze
        LIMITS   = { ratings: 10, max_ratings: 36, track_records: 5 }.freeze
        NAME     = "WallStreetZen"
        NOTE     = "WallStreetZen figures, refreshed daily; ratios are fractions (0.34 = 34%). Fair value and " \
                   "Zen Rating are WallStreetZen's own models. A track record's average_return and win_rate " \
                   "come from the analyst's past ratings. Signed out, the newest ratings are locked (no names)."

        description "WallStreetZen's view of a stock. rating: the Zen Rating (strong_buy, buy, hold, sell or " \
                    "strong_sell overall, from WallStreetZen's rank of ~4,600 stocks: top 5%, next 15%, " \
                    "middle 60%, next 15%, bottom 5%; A-F per component: value, growth, momentum, " \
                    "sentiment, safety, financials, AI) and the Zen Score (average of five 0-100 " \
                    "category scores, each the share of its checks passed), WallStreetZen's fair value " \
                    "and the upside to it, P/E, forward P/E, PEG against industry and market, recent price " \
                    "change, next earnings and dividend dates. analysts: consensus (buy/hold/sell counts, " \
                    "mean/high/low price target) and the newest analyst ratings with firm, analyst and price " \
                    "target, plus each analyst's track record (rank among ~5,600, win rate, average return, " \
                    "Sharpe) so you can weigh who is calling it. forecast: consensus EPS and revenue for the " \
                    "next years with growth against industry and market. ownership: largest shareholders."

        param :symbol, desc: "The stock ticker symbol (e.g. NVDA, BRK.B); US listings"
        param :sections,
              desc: "Comma list of rating, analysts, forecast, ownership, or 'all' (default: rating,analysts,forecast)",
              required: false
        param :ratings, desc: "Newest analyst ratings to list (default 10, max 36)", required: false

        def execute(symbol:, sections: nil, ratings: nil)
          ticker = symbol.upcase.strip
          limit  = rating_limit(ratings)
          report = WallStreetZen.chosen(sections).to_h { [it.to_sym, public_send(:"#{it}_section", ticker, limit)] }
          JSON.generate({ symbol: ticker, source: NAME, **report, note: NOTE })
        rescue StandardError => e
          "Error fetching WallStreetZen data for #{ticker}: #{e.message}"
        end

        # One method per name in SECTIONS, each taking the ticker and the ratings limit.

        # @return [Hash] the Zen Rating, valuation and coming dates
        def rating_section(ticker, _limit) = ZenReport.rating(zen_page(ticker, :overview))

        # @return [Hash] consensus EPS and revenue forecasts and growth
        def forecast_section(ticker, _limit) = ZenReport.forecast(zen_page(ticker, :forecast))

        # @return [Hash] ownership split and largest holders
        def ownership_section(ticker, _limit) = ZenReport.ownership(zen_page(ticker, :ownership))

        # The consensus, the newest ratings and the track records of up to
        # LIMITS[:track_records] analysts behind them.
        #
        # @param limit [Integer] ratings to list
        # @return [Hash]
        def analysts_section(ticker, limit)
          page   = zen_page(ticker, :forecast)
          recent = Array(page[:analyst_ratings]).first(limit)
          { **ZenReport.analysts(page, recent), track_records: track_records(recent) }
        end

        # @param ratings [Array<Hash>] analyst ratings
        # @return [Array<Hash>] one per named analyst, newest first
        def track_records(ratings)
          named = ratings.reject { it[:locked] || it[:analyst_slug].to_s.empty? }
          named.uniq { it[:analyst_slug] }.first(LIMITS[:track_records]).map { track_record(it) }
        end

        # @param rating [Hash] an analyst rating with :analyst_slug
        # @return [Hash] the analyst's track record, or why it could not be read
        def track_record(rating)
          slug, firm, analyst = rating.values_at(:analyst_slug, :firm_name, :analyst_name)
          { **ZenReport.track_record(zen_analyst(slug)), firm: firm }.compact
        rescue ApiError => e
          { analyst: analyst, error: e.message }
        end

        # @param sections [String, nil] the caller's comma list
        # @return [Array<String>]
        # @raise [ArgumentError] for a name not in SECTIONS
        def self.chosen(sections)
          names = sections.to_s.downcase.split(",").map(&:strip).reject(&:empty?)
          return DEFAULT if names.empty?
          return SECTIONS if names == ["all"]

          unknown = names - SECTIONS
          raise ArgumentError, "unknown section #{unknown.join(', ')}; use #{SECTIONS.join(', ')} or all" if unknown.any?

          names.uniq
        end

        # @param ratings [Object, nil] the caller's count
        # @return [Integer] LIMITS[:ratings] when none was given, otherwise clamped to 1..36
        def rating_limit(ratings) = ratings.nil? ? LIMITS[:ratings] : ratings.to_i.clamp(1, LIMITS[:max_ratings])

        # @param ticker [String]
        # @param name [Symbol] a page of SQA::WallStreetZen::Catalog::PAGES
        # @return [Hash] its normalized props
        def zen_page(ticker, name) = ::SQA::WallStreetZen.page(ticker, name).props

        # @param slug [String]
        # @return [Hash] the analyst page's normalized props
        def zen_analyst(slug) = ::SQA::WallStreetZen.analyst(slug).props
      end
    end
  end
end
