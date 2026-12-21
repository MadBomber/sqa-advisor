# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # Adds tickers the market store does not hold yet, so the screens and
      # correlations can read them: a few per request, so that an idea hunt
      # cannot fill the store with hundreds of downloads.
      class StoreTickers < RubyLLM::Tool
        include PriceHistory

        # New tickers one request may add.
        LIMIT = 5

        description "Downloads the daily price history of tickers SQA's market store does not hold yet " \
                    "(at most #{LIMIT} new ones per request), so RunScreen and Correlation can read them. " \
                    "Tickers already in the store are reported, not downloaded again."

        param :symbols, desc: "Comma-separated ticker symbols"

        class << self
          # @return [Array<String>] the tickers added during this request
          def added = @added ||= []

          # Starts a fresh allowance (called at the top of every user request).
          def reset = added.clear
        end

        def execute(symbols:)
          list = ScoutHelpers.ticker_list(symbols)
          return "Error: give one or more ticker symbols." if list.empty?

          JSON.generate({ tickers: list.map { store(it) }, new_allowed_left: LIMIT - StoreTickers.added.size })
        end

        # @param ticker [String]
        # @return [Hash] what the store holds for it now, or why it was not added
        def store(ticker)
          return StoreTickers.held(market_store, ticker, "in store") if market_store.price_count(ticker).positive?
          return { ticker: ticker.upcase, status: "refused: #{LIMIT} new tickers already added" } if
            StoreTickers.added.size >= LIMIT

          add(ticker)
        end

        # @param ticker [String]
        # @return [Hash]
        def add(ticker)
          StoreTickers.added << ticker
          refresh_prices(ticker)
          StoreTickers.held(market_store, ticker, "added")
        rescue StandardError => e
          { ticker: ticker.upcase, status: "failed", error: e.message }
        end

        # @param store [SQA::Store::Market]
        # @param ticker [String]
        # @param status [String]
        # @return [Hash] the status and what the store holds for the ticker
        def self.held(store, ticker, status)
          { ticker: ticker.upcase, status:, bars: store.price_count(ticker), last_date: store.last_price_date(ticker) }
        end
      end
    end
  end
end
