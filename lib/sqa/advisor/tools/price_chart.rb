# frozen_string_literal: true

require "fileutils"
require "tmpdir"

module SQA
  module Advisor
    module Tools
      # Draws a price chart from stored daily bars with sqa-chart (Vega-Lite,
      # rendered by vl-convert) and saves it as a PNG. The model cannot see
      # the image, so the result also carries the window's key numbers; the
      # user sees the chart when the report includes the returned Markdown
      # image line (the CLI draws such lines inline in iTerm2).
      class PriceChart < RubyLLM::Tool
        include PriceHistory

        TYPES       = %w[candle line].freeze
        NO_AVERAGES = %w[none no false].freeze

        description "Draw a price chart for one stock from SQA's stored daily bars: candlesticks " \
                    "(or a close-price line) with moving averages over a volume panel, saved as a " \
                    "PNG. To show it, put the returned `markdown` value in your report on a line by " \
                    "itself where the chart belongs; the user's terminal displays it there. You " \
                    "cannot see the image: the result's summary gives its key numbers. Use it when " \
                    "the user asks for a chart, or once per stock in the Technical Analysis section."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, HL)"
        param :range, desc: "Chart window: 1mo, 3mo, 6mo, 1y, 2y, 5y, 10y, max (default: 6mo)", required: false
        param :type, desc: "candle or line (default: candle; line reads better for 2y and longer)",
                     required: false
        param :sma, desc: "Moving-average periods, comma separated (default: 20,50; 'none' for none)",
                    required: false

        # @return [String] JSON with the chart path, its Markdown line, and a summary
        def execute(symbol:, range: "6mo", type: "candle", sma: "20,50")
          symbol  = symbol.upcase.strip
          periods = self.class.sma_periods(sma)
          chart   = build_chart(symbol, range, type, periods)
          path    = renderer.render(chart.spec, chart_path(symbol, range))

          JSON.generate({ symbol: symbol, range: range, chart: path,
                          markdown: "![#{symbol} #{range} price chart](#{path})",
                          **self.class.summary(chart.records, periods) })
        rescue StandardError => e
          "Error charting #{symbol}: #{e.message}"
        end

        # Refreshes the store for the ticker, then builds its chart over the range.
        #
        # @return [SQA::Chart::PriceChart]
        def build_chart(symbol, range, type, periods)
          refresh_prices(symbol)
          SQA::Chart::PriceChart.new(symbol, days: chart_days(symbol, range), type: self.class.chart_type(type),
                                             sma: periods, market: market_store)
        end

        # Calendar days the range covers; "max" spans the whole stored history.
        #
        # @param symbol [String]
        # @param range [String]
        # @param today [Date]
        # @return [Integer]
        def chart_days(symbol, range, today = Date.today)
          start = range_start(range, today)
          return (today - start).to_i if start

          coverage = market_store.coverage(symbol)
          first    = coverage[:first] or raise SQA::DataFetchError, "no stored prices for #{symbol}"
          (Date.parse(coverage[:last]) - Date.parse(first)).to_i
        end

        # @return [SQA::Chart::Renderer]
        def renderer = SQA::Chart::Renderer.new

        # Where charts are saved: SQA_ADVISOR_CHART_DIR, else a temp directory.
        #
        # @param env [#fetch]
        # @return [String]
        def chart_dir(env = ENV)
          env.fetch("SQA_ADVISOR_CHART_DIR") { File.join(Dir.tmpdir, "sqa-advisor-charts") }
        end

        # @param symbol [String]
        # @param range [String]
        # @param now [Time]
        # @return [String] A fresh PNG path in {#chart_dir}
        def chart_path(symbol, range, now = Time.now)
          dir = File.expand_path(chart_dir)
          FileUtils.mkdir_p(dir)
          File.join(dir, "#{symbol.downcase}-#{range}-#{now.strftime('%Y%m%d-%H%M%S')}.png")
        end

        class << self
          # @param value [String, Array, nil] "20,50", [20, 50], or "none"
          # @return [Array<Integer>]
          def sma_periods(value)
            items = Array(value).flat_map { it.to_s.split(",") }.map(&:strip).reject(&:empty?)
            return [] if items.empty? || NO_AVERAGES.include?(items.first.downcase)

            items.map { Integer(it) }
          end

          # @param value [String, nil]
          # @return [Symbol]
          # @raise [ArgumentError] On anything but candle or line
          def chart_type(value)
            name = value.to_s.strip.downcase
            name = "candle" if name.empty?
            raise ArgumentError, "unknown chart type '#{value}'; use #{TYPES.join(' or ')}" unless TYPES.include?(name)

            name.to_sym
          end

          # What the chart shows, in numbers the model can use.
          #
          # @param records [Array<Hash>] SQA::Chart::PriceChart#records
          # @param periods [Array<Integer>]
          # @return [Hash]
          def summary(records, periods)
            first, last = records.values_at(0, -1)

            { from: first["date"], to: last["date"], bars: records.size,
              first_close: first["close"].round(2), last_close: last["close"].round(2),
              change_pct: percent_change(first["close"], last["close"]),
              period_high: records.map { it["high"] }.max.round(2),
              period_low: records.map { it["low"] }.min.round(2),
              moving_averages: moving_averages(last, periods) }
          end

          # @return [Float] Percent change from `from` to `to`, two decimals
          def percent_change(from, to) = (((to / from) - 1) * 100).round(2)

          # @return [Hash{String => Hash}] Each SMA's last value and the close's distance from it
          def moving_averages(last, periods)
            periods.to_h do |period|
              label = SQA::Chart::Series.sma_label(period)
              value = last[label]
              [label, value && { value: value.round(2), close_vs_pct: percent_change(value, last["close"]) }]
            end
          end
        end
      end
    end
  end
end
