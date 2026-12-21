# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # The user's saved stock screens (sqa's `screens.yml`), and which of
      # them a stock matches today: its technical fingerprint.
      class ScreenCatalog < RubyLLM::Tool
        include ScoutHelpers

        description "The saved stock screens: each one's name, what it looks for and its condition over " \
                    "prices and TA-Lib indicators. Give a symbol to also see which screens that stock matches " \
                    "on its latest stored bar -- its technical fingerprint. Run those screens with RunScreen " \
                    "across the market store to find other stocks in the same technical situation."

        param :symbol, desc: "A ticker whose fingerprint to take (optional)", required: false

        def execute(symbol: nil)
          screens = library.screens.values
          reply   = { screens: screens.map { ScreenCatalog.entry(it) } }
          JSON.generate(symbol.to_s.strip.empty? ? reply : fingerprint(symbol.strip.downcase, screens).merge(reply))
        rescue StandardError => e
          "Error reading the saved screens: #{e.message}"
        end

        # @param screen [SQA::Screener::Screen]
        # @return [Hash] what the model needs to pick it
        def self.entry(screen) = { name: screen.name, description: screen.description, where: screen.where }.compact

        # Which screens a stock matches. Screens with no condition only rank
        # (top gainers): every stock "matches" them, so they are left out.
        #
        # @param ticker [String]
        # @param screens [Array<SQA::Screener::Screen>]
        # @return [Hash] the stock, its newest bar's date and the screens it matches
        def fingerprint(ticker, screens)
          raise "no stored daily bars for #{ticker.upcase}" if market_store.price_count(ticker).zero?

          matched = screens.select(&:where).select { matches?(it, ticker) }.map(&:name)
          { symbol: ticker.upcase, as_of: market_store.last_price_date(ticker), matches: matched }
        end

        # @param screen [SQA::Screener::Screen]
        # @param ticker [String]
        # @return [Boolean]
        def matches?(screen, ticker)
          screen.screener(tickers: [ticker], stale: :keep, store: market_store).run.any?
        end

        # @return [SQA::Screener::Library]
        def library = SQA::Screener::Library.new(screens_path)

        # @return [Pathname] the screens file sqa is configured to use
        def screens_path = SQA::Screener::Library.default_path
      end
    end
  end
end
