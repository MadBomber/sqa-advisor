# frozen_string_literal: true

require "tmpdir"

module SQA
  module Advisor
    # Fills SQA's market store with daily bars for a watchlist, so the
    # store-backed tools (technical analysis, indicators, risk metrics, the
    # strategy lab, the stored quote) have data even when every price source
    # is refusing requests later. Run while a source is answering; after
    # that each ticker needs only small incremental updates.
    #
    # With `mode: :refetch` each ticker's whole history is downloaded again,
    # as if new, into a scratch store; it replaces the stored rows only when
    # it is longer, so a failed or short refetch never loses stored bars.
    class Preloader
      include Tools::PriceHistory

      # What happened to one ticker: bars stored and through when, or the error.
      # `note` says what a refetch did.
      Result = Data.define(:symbol, :bars, :last_date, :source, :error, :note) do
        # @param store [SQA::Store::Market]
        # @return [Result] what the store now holds for `symbol`
        def self.stored(store, symbol, note: nil)
          new(symbol:, bars: store.price_count(symbol), last_date: store.last_price_date(symbol),
              source: store.stock(symbol)&.fetch("source", nil), error: nil, note:)
        end

        # @return [Result]
        def self.failed(symbol, bars, error)
          new(symbol:, bars:, last_date: nil, source: nil, error:, note: nil)
        end

        def ok? = error.nil?

        # @return [String] e.g. "✓ PAAS   1254 bars through 2026-12-08 (fmp)"
        def line
          name = symbol.ljust(6)
          return "✗ #{name} #{error}" unless ok?

          "✓ #{name} #{bars} bars through #{last_date} (#{source})#{" -- #{note}" if note}"
        end
      end

      # Copies one ticker's record and rows from `scratch` into `store` when
      # the scratch history is longer.
      #
      # @param store [SQA::Store::Market] the store to update
      # @param scratch [SQA::Store::Market] holding a freshly fetched history
      # @return [String] what was done, for Result#note
      def self.adopt_if_longer(store, scratch, symbol)
        fresh = scratch.price_count(symbol)
        kept = store.price_count(symbol)
        if fresh <= kept
          source = scratch.stock(symbol)&.fetch("source", nil)
          return "kept: refetch got #{fresh} bars from #{source || 'nowhere'}, not more than #{kept}"
        end

        replace(store, scratch, symbol)
        "replaced #{kept} stored bars"
      end

      # Swaps `symbol`'s record and rows in `store` for those in `scratch`, in one transaction.
      def self.replace(store, scratch, symbol)
        record = scratch.stock(symbol)
        store.transaction do
          store.delete_stock(symbol)
          store.save_stock(ticker: symbol, **record.slice("source", "name", "exchange", "overview", "indicators")
                                                   .transform_keys(&:to_sym))
          store.save_prices(symbol, scratch.prices(symbol))
        end
      end

      # Reads symbols from words or from files of words: commas, spaces and
      # newlines separate them; "#" starts a comment.
      #
      # @param args [Array<String>] symbols, comma lists, or paths to files
      # @param file [#file?, #read] injectable for tests
      # @return [Array<String>] upcased, unique, in order
      def self.symbols(args, file: File)
        words = args.flat_map { |arg| file.file?(arg) ? file.read(arg).gsub(/#.*$/, "") : arg }
        words.flat_map { it.split(/[\s,]+/) }.reject(&:empty?).map(&:upcase).uniq
      end

      # @param pause [Numeric] seconds between tickers, to go easy on the sources
      MODES = %i[update refetch].freeze

      # @param mode [Symbol] :update brings stored histories up to date;
      #   :refetch downloads them again (see the class comment)
      def initialize(pause: 1.0, sleeper: Kernel, mode: :update)
        raise ArgumentError, "unknown mode #{mode.inspect}" unless MODES.include?(mode)

        @pause   = pause
        @sleeper = sleeper
        @mode    = mode
      end

      # Refreshes each ticker in turn, yielding each Result as it completes.
      #
      # @param symbols [Array<String>]
      # @yieldparam result [Result]
      # @return [Array<Result>]
      def run(symbols)
        symbols.each_with_index.map do |symbol, index|
          @sleeper.sleep(@pause) if index.positive? && @pause.positive?
          load(symbol).tap { yield it if block_given? }
        end
      end

      # @param symbol [String]
      # @return [Result]
      def load(symbol)
        return refetch(symbol) if @mode == :refetch

        refresh_prices(symbol)
        Result.stored(market_store, symbol)
      rescue StandardError => e
        Result.failed(symbol, market_store.price_count(symbol), e.message)
      end

      # Downloads `symbol`'s whole history into a scratch store, starting from
      # the new-ticker source, and keeps it only if it is longer.
      #
      # @param symbol [String]
      # @return [Result]
      def refetch(symbol)
        store = market_store
        with_scratch_store do |scratch|
          fetch_into(scratch, symbol)
          Result.stored(store, symbol, note: self.class.adopt_if_longer(store, scratch, symbol))
        end
      end

      # @param store [SQA::Store::Market]
      # @return [SQA::Stock]
      def fetch_into(store, symbol)
        SQA::Stock.new(ticker: symbol, source: new_ticker_source, store:)
      end

      # Yields a market store in a temporary directory, removed afterwards.
      def with_scratch_store
        Dir.mktmpdir("sqa-advisor-refetch") do |dir|
          scratch = SQA::Store::Market.new(File.join(dir, "sqa.db"))
          yield scratch
        ensure
          scratch&.close
        end
      end
    end
  end
end
