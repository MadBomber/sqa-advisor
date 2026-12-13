# frozen_string_literal: true

require "date"

module SQA
  module Advisor
    module Tools
      # Daily price history for the tools that analyse it, read from SQA's
      # market store (`sqa.db` in `SQA_DATA_DIR`) rather than fetched per call.
      #
      # Loading goes through `SQA::Stock`, which owns the store's freshness
      # policy: it fetches full history for a ticker the store has never seen,
      # appends whatever is newer than the last stored bar, and falls back to
      # the stored rows when the upstream source is unavailable.
      module PriceHistory
        # Source for a ticker the store has not seen yet when no FMP key is set.
        # Yahoo needs no API key.
        DEFAULT_SOURCE = :yahoo_finance

        # Preferred source for a new ticker when FMP_API_KEY is set. SQA::Stock
        # falls back to Yahoo by itself if FMP cannot serve the symbol, and then
        # records Yahoo as the ticker's source, so a Yahoo rate limit no longer
        # leaves a new ticker with no source to try.
        KEYED_SOURCE = :fmp

        # Range label => calendar months back from today. "max" is unbounded.
        RANGE_MONTHS = {
          "1mo" => 1, "3mo" => 3, "6mo" => 6,
          "1y" => 12, "2y" => 24, "5y" => 60, "10y" => 120
        }.freeze
        FULL_RANGE = "max"

        PRICE_COLUMNS = %w[open_price high_price low_price close_price].freeze

        # Refreshes the store for a ticker, then returns its stored daily rows.
        #
        # @param symbol [String] Ticker symbol, any case
        # @param range [String] One of RANGE_MONTHS' keys, or "max"
        # @param today [Date] Anchor for the range; injectable for tests
        # @return [Array<Hash>] Oldest-first rows keyed by the `prices` columns
        # @raise [ArgumentError] On an unknown range
        # @raise [SQA::DataFetchError] If nothing is stored and nothing can be fetched
        def price_history(symbol, range:, today: Date.today)
          from = range_start(range, today)
          refresh_prices(symbol)
          complete_rows(market_store.prices(symbol, from: from))
        end

        # @return [SQA::Store::Market] The store the tools read from
        def market_store = SQA::Store.market

        # Brings the store up to date for one ticker.
        #
        # @param symbol [String]
        # @return [SQA::Stock]
        def refresh_prices(symbol)
          SQA::Stock.new(ticker: symbol, source: price_source(symbol), store: market_store)
        end

        # The source a ticker's rows already came from, so an update never
        # appends one provider's price basis onto another's. A ticker with no
        # stored rows is new, whatever source an earlier failed fetch recorded.
        #
        # @param symbol [String]
        # @return [Symbol]
        def price_source(symbol)
          store = market_store
          return new_ticker_source if store.price_count(symbol).zero?

          store.stock(symbol)&.fetch("source", nil)&.to_sym || new_ticker_source
        end

        # @param env [#[]] where FMP_API_KEY is looked up; injectable for tests
        # @return [Symbol] KEYED_SOURCE when an FMP key is set, else DEFAULT_SOURCE
        def new_ticker_source(env = ENV)
          env["FMP_API_KEY"].to_s.empty? ? DEFAULT_SOURCE : KEYED_SOURCE
        end

        # The rows inside `range`, counted back from the last row's date rather
        # than today, so a store that is a few days stale still yields a full window.
        #
        # @param rows [Array<Hash>] oldest-first
        # @param range [String]
        # @return [Array<Hash>]
        def within_range(rows, range)
          PriceStats.within(rows, range_months(range))
        end

        # The longer of `range` and one year, so 52-week statistics can always
        # be computed alongside a shorter analysis window.
        #
        # @param range [String]
        # @return [String]
        def at_least_a_year(range)
          months = RANGE_MONTHS[range.to_s.downcase.strip]
          months && months < 12 ? "1y" : range
        end

        # Calendar days the range covers; "max" spans the whole stored history.
        #
        # @param symbol [String]
        # @param range [String]
        # @param today [Date]
        # @return [Integer]
        # @raise [SQA::DataFetchError] for "max" when nothing is stored
        def chart_days(symbol, range, today = Date.today)
          start = range_start(range, today)
          return (today - start).to_i if start

          coverage = market_store.coverage(symbol)
          first    = coverage[:first] or raise SQA::DataFetchError, "no stored prices for #{symbol}"
          (Date.parse(coverage[:last]) - Date.parse(first)).to_i
        end

        # @param range [String]
        # @param today [Date]
        # @return [Date, nil] Inclusive lower bound, or nil for full history
        # @raise [ArgumentError] On an unknown range
        def range_start(range, today = Date.today)
          months = range_months(range)
          months && (today << months)
        end

        # @param range [String]
        # @return [Integer, nil] months the range spans; nil for "max"
        # @raise [ArgumentError] On an unknown range
        def range_months(range)
          label = range.to_s.downcase.strip
          return nil if label == FULL_RANGE

          RANGE_MONTHS.fetch(label) do
            raise ArgumentError, "unknown range '#{range}'; use one of #{[*RANGE_MONTHS.keys, FULL_RANGE].join(', ')}"
          end
        end

        # Drops rows with a missing OHLC value (a holiday, a still-forming bar).
        #
        # @param rows [Array<Hash>]
        # @return [Array<Hash>]
        def complete_rows(rows)
          rows.select { complete_row?(it) }
        end

        # @param row [Hash]
        # @return [Boolean] true when every OHLC value is numeric
        def complete_row?(row)
          PRICE_COLUMNS.all? { row[it].is_a?(Numeric) }
        end

        # @param row [Hash]
        # @return [Array<Float>] open, high, low, close
        def ohlc(row) = PRICE_COLUMNS.map { row[it].to_f }

        # The dividend/split adjusted close, or the plain close when the
        # stored row carries none.
        #
        # @param row [Hash]
        # @return [Float]
        def adjusted_close(row)
          adjusted = row["adj_close_price"]
          (adjusted.is_a?(Numeric) ? adjusted : row["close_price"]).to_f
        end
      end
    end
  end
end
