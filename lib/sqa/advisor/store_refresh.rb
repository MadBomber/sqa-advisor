# frozen_string_literal: true

module SQA
  module Advisor
    # Brings SQA's market store up to date in a background thread while the
    # advisor starts, so that screens across every stored ticker see the
    # latest bars. It runs SQA::Refresh (Alpaca batches; tickers already
    # holding the last completed session are skipped) over its own
    # connection to sqa.db: on the tools' shared connection, their writes
    # would join the refresh's open transactions.
    #
    # Nothing is printed from the thread. The REPL asks for {#report} when it
    # can show a line, and {#wait} lets anything that needs fresh bars wait
    # for them.
    #
    #   refresh = StoreRefresh.new.start
    #   refresh.wait(30)&.line   # => "Market store refreshed in 4.2 s: updated 310, current 4."
    class StoreRefresh
      # Alpaca's keys, which SQA::Refresh's batches need.
      KEYS = %w[APCA_API_KEY_ID APCA_API_SECRET_KEY].freeze

      # How the refresh ended: SQA::Refresh's tally, or the error that
      # stopped it, and how long it took.
      Result = Data.define(:summary, :error, :seconds) do
        # @return [Boolean] true when the refresh ran to the end
        def ok? = error.nil?

        # @return [String] one line for the terminal
        def line
          return "Market store refresh failed: #{error.message}" unless ok?

          "Market store refreshed in #{seconds.round(1)} s: #{summary}"
        end

        # @return [Symbol] how the terminal shows {#line}: dim, or yellow on failure
        def style = ok? ? :dim : :yellow
      end

      # Stands in for a startup refresh that will not run, and says why. It
      # answers the same calls as StoreRefresh, doing nothing.
      Off = Data.define(:reason) do
        # @return [String] for the banner
        def state = "not refreshed (#{reason})"

        def start = self

        def running? = false

        def wait(_timeout = nil) = nil

        def report = nil

        def close = nil
      end

      # The startup refresh the advisor's options ask for.
      #
      # @param options [Hash] the CLI's options; `refresh: false` is --no-refresh
      # @param env [Hash] the environment, for Alpaca's keys
      # @param refresh [Hash] keywords of {#initialize}
      # @return [StoreRefresh, Off] not yet started
      def self.for(options, env, **refresh)
        return Off.new(reason: "--no-refresh") unless options[:refresh]
        return Off.new(reason: "#{KEYS.join(' and ')} not set") unless keys?(env)

        new(**refresh)
      end

      # @param env [Hash] the environment
      # @return [Boolean] true when both of Alpaca's keys are set
      def self.keys?(env) = KEYS.all? { !env[it].to_s.strip.empty? }

      # @return [SQA::Store::Market] a connection of its own to SQA's market store
      def self.open_store = SQA::Store::Market.new(SQA::Store.market_path)

      # @param open_store [#call] returns the store to refresh, which is closed afterwards
      # @param refresher [Class] built with market:, answering #run and #tally
      # @param clock [#call] returns seconds, for the time taken
      def initialize(open_store: StoreRefresh.method(:open_store), refresher: SQA::Refresh,
                     clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
        @open_store = open_store
        @refresher  = refresher
        @clock      = clock
        @thread     = nil
        @result     = nil
        @reported   = false
      end

      # @return [String] for the banner
      def state = "refreshing in the background"

      # Starts the refresh in a background thread, once.
      #
      # @return [self]
      def start
        @thread ||= Thread.new { perform }
        self
      end

      # Refreshes the store and keeps the {Result}; what the thread runs.
      #
      # @return [Result]
      def perform
        began          = @clock.call
        summary, error = outcome
        @result        = Result.new(summary:, error:, seconds: @clock.call - began)
      end

      # @return [Array(String, nil), Array(nil, StandardError)] the tally, or
      #   the error that stopped the refresh
      def outcome
        store = @open_store.call
        run   = @refresher.new(market: store)
        [run.tally(run.run), nil]
      rescue StandardError => e
        [nil, e]
      ensure
        store&.close
      end

      # @return [Boolean] true while the refresh is still going
      def running? = @thread&.alive? || false

      # Waits for the refresh to end.
      #
      # @param timeout [Numeric, nil] the most seconds to wait; nil for as long as it takes
      # @return [Result, nil] nil when it has not ended (or never started)
      def wait(timeout = nil)
        @thread&.join(timeout)
        @result
      end

      # The result, the first time it is asked for once the refresh has ended.
      #
      # @return [Result, nil] nil before the end, and every time after the first
      def report
        return if @reported || @result.nil?

        @reported = true
        @result
      end

      # Stops a refresh still going when the advisor exits. SQLite rolls
      # back the transaction it was in, so the store keeps whole batches only.
      #
      # @return [void]
      def close = @thread&.kill
    end
  end
end
