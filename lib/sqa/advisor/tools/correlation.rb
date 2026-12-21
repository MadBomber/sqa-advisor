# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # How a stock's daily returns move with other stocks', from the market
      # store: the least correlated are hedge and diversification candidates,
      # the most correlated move like it.
      class Correlation < RubyLLM::Tool
        include ScoutHelpers

        # Stocks listed at each end by default, and at most.
        COUNT = 5
        MAX_COUNT = 15

        NOTE = "Pearson correlation of daily close-to-close returns on the days both traded. Past co-movement " \
               "only: it says nothing about whether two stocks will keep moving together or apart."

        description "Correlation of a stock's daily returns with other stocks' in SQA's market store, over " \
                    "the last N trading days. Without tickers it compares every stored stock and lists the " \
                    "least correlated (hedge and diversification candidates) and the most correlated (stocks " \
                    "that move like it). With tickers (a portfolio's holdings, or candidates) it lists those."

        param :symbol, desc: "The stock ticker symbol"
        param :tickers, desc: "Comma-separated tickers to compare with (default: every stored stock)",
                        required: false
        param :days, desc: "Trading days of returns (default #{SQA::Correlation::DEFAULT_DAYS})", required: false
        param :count, desc: "Stocks at each end when comparing the whole store (default #{COUNT})",
                      required: false

        def execute(symbol:, tickers: nil, days: nil, count: nil)
          ticker = symbol.strip.downcase
          window = days ? Integer(days).clamp(20, 1_000) : SQA::Correlation::DEFAULT_DAYS
          pairs  = SQA::Correlation.against(ticker, market: market_store, days: window,
                                                    **ScoutHelpers.tickers_option(tickers))
          JSON.generate(Correlation.reply(ticker, window, pairs, tickers ? nil : Correlation.ends(count)))
        rescue StandardError => e
          "Error computing correlations for #{symbol}: #{e.message}"
        end

        # @param count [Object, nil] the caller's count
        # @return [Integer] {COUNT} when none was given, otherwise 1..{MAX_COUNT}
        def self.ends(count) = count.nil? ? COUNT : Integer(count).clamp(1, MAX_COUNT)

        # @param ticker [String]
        # @param days [Integer]
        # @param pairs [Array<SQA::Correlation::Pair>] least correlated first
        # @param ends [Integer, nil] how many at each end; nil lists every pair
        # @return [Hash]
        def self.reply(ticker, days, pairs, ends)
          rows = pairs.map { { ticker: it.ticker.upcase, correlation: it.correlation.round(3), days: it.days } }
          base = { symbol: ticker.upcase, days:, compared: rows.size, note: NOTE }
          return base.merge(correlations: rows) unless ends

          base.merge(least_correlated: rows.first(ends), most_correlated: rows.last(ends).reverse)
        end
      end
    end
  end
end
