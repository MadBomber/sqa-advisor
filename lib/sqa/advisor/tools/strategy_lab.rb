# frozen_string_literal: true

require_relative "../iteration_budget"

module SQA
  module Advisor
    module Tools
      # Backtests a rule-based strategy and runs the checks that tell a real
      # edge from an overfit one (SQA::Lab). Returns a Markdown report.
      class StrategyLab < RubyLLM::Tool
        include PriceHistory

        Lab = SQA::Lab

        STRATEGIES = {
          "sma_cross" => {
            logic: "long while the fast SMA is above the slow SMA, otherwise flat",
            rows: { name: "fast", lo: 5, hi: 50, integer: true },
            cols: { name: "slow", lo: 20, hi: 200, integer: true },
            defaults: [20, 60],
            valid: ->(fast, slow) { fast < slow },
            signal: ->(bars, fast, slow) { Lab::Signals.sma_cross(bars, fast: fast, slow: slow) }
          },
          "rsi_reversion" => {
            logic: "buy when RSI(14) falls below the entry level, go flat once it recovers above the exit level",
            rows: { name: "entry", lo: 15, hi: 45, integer: true },
            cols: { name: "exit", lo: 40, hi: 80, integer: true },
            defaults: [30, 55],
            valid: ->(entry, exit) { entry < exit },
            signal: ->(bars, entry, exit) { Lab::Signals.rsi_reversion(bars, entry: entry, exit: exit) }
          },
          "breakout" => {
            logic: "buy a close above the prior N-day high, go flat on a close below the prior M-day low",
            rows: { name: "entry_days", lo: 10, hi: 100, integer: true },
            cols: { name: "exit_days", lo: 5, hi: 50, integer: true },
            defaults: [55, 20],
            valid: nil,
            signal: ->(bars, entry, exit) { Lab::Signals.breakout(bars, entry: entry, exit: exit) }
          }
        }.freeze

        MIN_BARS = 300

        class << self
          # Shared by every instance: the limit is per user request, not per tool object.
          def budget = @budget ||= IterationBudget.new
        end

        description "Backtest a rule-based trading strategy on daily bars from the local SQA market store " \
                    "and VALIDATE it. Fills at the next " \
                    "open, charges a per-side cost, and reports: comparison with buy-and-hold, a look-ahead " \
                    "test, a Monte Carlo permutation p-value, a parameter-plateau scan, walk-forward " \
                    "out-of-sample results, execution sensitivity and a PASS / CAUTION / FAIL verdict. " \
                    "Strategies: sma_cross (fast,slow), rsi_reversion (entry,exit), breakout (entry_days," \
                    "exit_days). Limited to a few evaluations per user request -- do not re-run to hunt " \
                    "for a better-looking result."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, SPY)"
        param :strategy, desc: "One of: sma_cross, rsi_reversion, breakout"
        param :params,
              desc: "Optional: the two parameter values, comma separated (e.g. '20,60'). Defaults per strategy.",
              required: false
        param :range,
              desc: "History to test on: 2y, 5y, 10y or max (default: 10y). Longer is better.",
              required: false
        param :fee_pct,
              desc: "Optional per-side trading cost in percent (default 0.10). 0 is allowed but flagged.",
              required: false

        # One evaluation the agent asked for: the tool's raw arguments plus the
        # interpretation of them (strategy spec, parameter values, fee).
        Request = Data.define(:symbol, :strategy, :params, :range, :fee_pct) do
          def initialize(symbol:, strategy:, params: nil, range: "10y", fee_pct: nil)
            super(symbol: symbol.to_s.upcase.strip, strategy:, params:, range:, fee_pct:)
          end

          # @return [Hash, nil] the STRATEGIES entry, nil for an unknown name
          def spec = STRATEGIES[strategy.to_s.downcase.strip]

          # "20,60" -> [20, 60]; blank -> the strategy's defaults; anything
          # malformed raises with a usable message.
          def current
            defaults = spec[:defaults]
            return defaults if params.to_s.strip.empty?

            values = params.to_s.split(",").map { Integer(it.strip) }
            raise ArgumentError, "params needs exactly two whole numbers, e.g. '#{defaults.join(',')}'" unless values.size == 2

            values
          end

          # Percent per side -> fraction; nil keeps the Lab's default.
          def fee
            return nil if fee_pct.to_s.strip.empty?

            Float(fee_pct) / 100.0
          end

          # Identifies this evaluation for the iteration budget.
          def signature = [symbol, strategy, current, range, fee_pct]

          # @return [Hash] keyword arguments for SQA::Lab.evaluate
          def lab_options
            rule = spec
            { signal: rule[:signal], current:, rows: rule[:rows], cols: rule[:cols], valid: rule[:valid],
              fee:, name: strategy, symbol: }
          end

          def logic = spec[:logic]
        end

        def execute(symbol:, strategy:, params: nil, range: "10y", fee_pct: nil)
          request = Request.new(symbol:, strategy:, params:, range:, fee_pct:)
          return "Unknown strategy '#{strategy}'. Choose one of: #{STRATEGIES.keys.join(', ')}." unless request.spec

          budget.refusal(request.signature) || evaluate(request)
        rescue StandardError => e
          "Error evaluating #{strategy} on #{request&.symbol || symbol}: #{e.message}"
        end

        private

        def budget = self.class.budget

        # Loads the bars, spends one evaluation and reports it.
        #
        # @param request [Request]
        # @return [String] Markdown report, or why there is not enough history
        def evaluate(request)
          symbol = request.symbol
          bars   = bars_from_rows(price_history(symbol, range: request.range))
          return "Not enough daily history for #{symbol} (#{bars&.size || 0} bars; need #{MIN_BARS}+)." unless bars && bars.size >= MIN_BARS

          budget.spend(request.signature)
          report(request, Lab.evaluate(bars, **request.lab_options))
        end

        # @param request [Request]
        # @param evaluation [#to_markdown] the SQA::Lab result
        def report(request, evaluation)
          "#{evaluation.to_markdown}\n\nRule tested: #{request.logic}.\n#{budget.status}"
        end

        # Stored daily rows -> SQA::Lab::Bars on the adjusted-close basis.
        #
        # @param rows [Array<Hash>] oldest-first rows from the market store
        # @return [SQA::Lab::Bars, nil] nil when there are too few rows to build from
        def bars_from_rows(rows)
          return nil if rows.size < 2

          build_bars(rows.map { |row| bar_values(row) })
        end

        # @return [Array] [date, open, high, low, close, adjusted_close]
        def bar_values(row)
          [Date.parse(row["timestamp"]), *ohlc(row), adjusted_close(row)]
        end

        def build_bars(rows)
          dates, opens, highs, lows, closes, adjusted = rows.transpose
          rebase = ->(values) { Lab::Bars.rebase(values, closes, adjusted) }

          Lab::Bars.build(dates: dates, opens: rebase.call(opens), highs: rebase.call(highs),
                          lows: rebase.call(lows), closes: adjusted)
        end
      end
    end
  end
end
