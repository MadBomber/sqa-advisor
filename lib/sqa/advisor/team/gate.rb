# frozen_string_literal: true

module SQA
  module Advisor
    class Team
      # Decides whether the scout looks for alternatives on an investment
      # opinion the user did not ask alternatives for: only when a stock
      # asked about shows warning signs. Plain code, no model, so the same
      # numbers always give the same answer.
      #
      # The warning signs, per stock:
      # - a bearish saved screen matches its latest bar ({WARNING_SCREENS},
      #   those the user's screens file has);
      # - WallStreetZen's Zen Rating is sell or strong_sell;
      # - its price is {OVERVALUED} or more above WallStreetZen's fair value.
      #
      # A source that cannot be read gives no sign rather than an error. The
      # WallStreetZen page is cached an hour, so it is usually the one the
      # data analyst has just read.
      class Gate
        # Saved screens whose match is a warning sign.
        WARNING_SCREENS = %w[death_cross strong_trend_down overbought macd_bearish_cross above_upper_bollinger
                             bearish_engulfing evening_star gap_down].freeze

        # Zen Ratings that are a warning sign.
        WEAK_RATINGS = %w[sell strong_sell].freeze

        # Fair value upside (fair value / price - 1) at or below which the
        # price counts as well above fair value: -0.2 is a price 25% above it.
        OVERVALUED = -0.2

        # Stocks checked per request, at most.
        MAX_SYMBOLS = 3

        # @param catalog [Tools::ScreenCatalog] reads the screens and the store
        # @param zen [Tools::WallStreetZen] reads WallStreetZen pages
        def initialize(catalog: Tools::ScreenCatalog.new, zen: Tools::WallStreetZen.new)
          @catalog = catalog
          @zen     = zen
        end

        # @param symbols [Array<String>] the stocks asked about
        # @return [Array<String>] every warning sign found, one line each
        def reasons(symbols) = symbols.first(MAX_SYMBOLS).flat_map { technical(it) + valuation(it) }

        # @param symbol [String]
        # @return [Array<String>] the bearish screens it matches today
        def technical(symbol)
          screens = @catalog.library.screens.values.select { WARNING_SCREENS.include?(it.name) }
          matched = @catalog.fingerprint(symbol.downcase, screens)[:matches]
          matched.map { "#{symbol.upcase} matches the #{it} screen" }
        rescue StandardError
          []
        end

        # @param symbol [String]
        # @return [Array<String>] its weak Zen Rating or rich price, by WallStreetZen
        def valuation(symbol) = Gate.zen_signs(@zen, symbol.upcase)

        # @param zen [Tools::WallStreetZen]
        # @param ticker [String]
        # @return [Array<String>] see {.zen_reasons}; none when the page cannot be read
        def self.zen_signs(zen, ticker)
          zen_reasons(ticker, Tools::ZenReport.rating(zen.zen_page(ticker, :overview)))
        rescue StandardError
          []
        end

        # @param ticker [String]
        # @param rating [Hash] as Tools::ZenReport.rating gives it
        # @return [Array<String>]
        def self.zen_reasons(ticker, rating)
          grade  = rating.dig(:zen_rating, :zen_rating).to_s
          upside = rating.dig(:valuation, :fair_value_upside)
          reasons = []
          reasons << "#{ticker} has a Zen Rating of #{grade}" if WEAK_RATINGS.include?(grade)
          reasons << "#{ticker} trades #{premium(upside)}% above WallStreetZen's fair value" if upside&.<=(OVERVALUED)
          reasons
        end

        # @param upside [Float] fair value / price - 1, negative
        # @return [Integer] how far the price is above fair value, in percent
        def self.premium(upside) = (((1 / (1 + upside)) - 1) * 100).round
      end
    end
  end
end
