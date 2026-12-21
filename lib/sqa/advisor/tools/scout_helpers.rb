# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # What the scout's tools share: reading ticker lists the model writes,
      # tidying rows for the reply, and the market store they read.
      module ScoutHelpers
        # The most tickers one call takes.
        MAX_TICKERS = 50

        # @param text [String, Array, nil] tickers separated by commas or spaces
        # @return [Array<String>] lower-cased, once each, at most {MAX_TICKERS}
        def self.ticker_list(text)
          Array(text).join(",").split(/[\s,]+/).map(&:downcase).reject(&:empty?).uniq.first(MAX_TICKERS)
        end

        # @param text [String, Array, nil]
        # @return [Hash] `{ tickers: [...] }`, or nothing when no tickers were given
        def self.tickers_option(text)
          list = ticker_list(text)
          list.empty? ? {} : { tickers: list }
        end

        # @param row [Hash] a screener row or similar, keyed by name
        # @return [Hash] the ticker upper-cased, numbers rounded to 4 places
        def self.tidy(row)
          row.to_h { |key, value| [key, value.is_a?(Float) ? value.round(4) : value] }
             .merge("ticker" => row["ticker"].to_s.upcase)
        end

        # @return [SQA::Store::Market] the store the tools read
        def market_store = SQA::Store.market
      end
    end
  end
end
