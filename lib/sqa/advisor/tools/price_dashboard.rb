# frozen_string_literal: true

require "uri"

module SQA
  module Advisor
    module Tools
      # Writes an interactive, single-page technical dashboard for one stock
      # with sqa-chart's SQA::Chart::Dashboard: candles with moving averages,
      # Bollinger bands, volume profile, RSI, MACD, oscillators, performance
      # against peers, drawdown, a daily-return heatmap and a snapshot grid,
      # zoomable in a web browser. The model cannot see the page, so the
      # result also carries the snapshot's figures.
      class PriceDashboard < RubyLLM::Tool
        include PriceHistory
        include ChartFiles

        DEFAULT_PEERS = "SPY"
        # Opens a written page in the default browser (macOS `open`).
        BROWSER = ->(path) { system("open", path) }
        RECENT_PATTERNS = 5

        description "Write an interactive HTML technical dashboard for one stock from SQA's stored " \
                    "daily bars: candles with moving averages, Bollinger bands, volume profile, RSI, " \
                    "MACD, oscillators, performance against peer tickers, drawdown, a daily-return " \
                    "heatmap and a snapshot grid, all zoomable in a web browser. Put the returned " \
                    "`markdown` link in your report so the user can open it. You cannot see the page: " \
                    "the result's snapshot gives its figures. When `opened` is true the page is " \
                    "already open in the user's browser; say so. Use it when the user asks for a " \
                    "dashboard or an interactive chart; use PriceChart for a picture in the report."

        param :symbol, desc: "The stock ticker symbol (e.g. NVDA)"
        param :range, desc: "Window: 1mo, 3mo, 6mo, 1y, 2y, 5y, 10y, max (default: 1y)", required: false
        param :peers, desc: "Comparison tickers, comma separated (default: SPY)", required: false

        class << self
          # Called with each written page's path, e.g. {BROWSER}; nil (the
          # default) leaves opening it to the user.
          #
          # @return [#call, nil]
          attr_accessor :opener

          # Turns opening pages in the browser on or off (`sqa-advisor --open`).
          # :reek:ControlParameter -- an on/off switch by design
          #
          # @param enabled [Boolean]
          # @return [#call, nil] the opener now set
          def open_in_browser(enabled)
            self.opener = enabled ? BROWSER : nil
          end
        end

        # @return [String] JSON with the page path, a Markdown link, whether it
        #   was opened, and the snapshot
        def execute(symbol:, range: "1y", peers: DEFAULT_PEERS)
          symbol = symbol.upcase.strip
          board  = build_dashboard(symbol, range, self.class.peer_list(peers))
          path   = board.write(chart_file(symbol, range, "html"))
          JSON.generate(self.class.deliver(symbol, range, path, board.data))
        rescue StandardError => e
          "Error building dashboard for #{symbol}: #{e.message}"
        end

        # Refreshes the store for the stock, its peers and the beta benchmark,
        # then builds the dashboard over the range.
        #
        # @param symbol [String]
        # @param range [String]
        # @param peers [Array<String>]
        # @return [SQA::Chart::Dashboard]
        def build_dashboard(symbol, range, peers)
          refresh_prices(symbol)
          (peers + [SQA::Chart::Dashboard::Dataset::BENCHMARK.upcase]).uniq.each { refresh_quietly(it) }
          SQA::Chart::Dashboard.new(symbol, days: dashboard_days(symbol, range), peers: peers, market: market_store)
        end

        # Round calendar days for the range: 30 a month, 365 a year. The
        # dashboard counts back from the last stored bar and labels its window
        # and range buttons from these ("6M", "1Y"); "max" spans the stored history.
        #
        # @param symbol [String]
        # @param range [String]
        # @return [Integer]
        def dashboard_days(symbol, range)
          months = range_months(range)
          return [chart_days(symbol, range), SQA::Chart::Dashboard::MIN_DAYS].max unless months

          self.class.round_days(months)
        end

        # Refreshes a peer or the benchmark. A peer that cannot be fetched is
        # left out of the comparison rather than failing the dashboard.
        #
        # @param symbol [String]
        # @return [SQA::Stock, nil]
        def refresh_quietly(symbol)
          refresh_prices(symbol)
        rescue StandardError
          nil
        end

        class << self
          # Opens a written page when an {.opener} is set, and builds the
          # tool's result for it.
          #
          # @param symbol [String]
          # @param range [String]
          # @param path [String] the written page
          # @param data [Hash] SQA::Chart::Dashboard#data
          # @return [Hash]
          def deliver(symbol, range, path, data)
            opener&.call(path)
            { symbol: symbol, range: range, dashboard: path, opened: !opener.nil?,
              markdown: "[#{symbol} #{range} interactive dashboard](#{file_url(path)})", **summary(data) }
          end

          # @param value [String, Array, nil] "SPY,QQQ" or ["SPY", "QQQ"]
          # @return [Array<String>] upper-cased tickers; SPY when none are given
          def peer_list(value)
            list = Array(value).flat_map { it.to_s.split(",") }.map { it.strip.upcase }.reject(&:empty?)
            list.empty? ? [DEFAULT_PEERS] : list.uniq
          end

          # @param months [Integer]
          # @return [Integer] 365 a whole year, else 30 a month
          def round_days(months)
            years, rest = months.divmod(12)
            rest.zero? ? years * 365 : months * 30
          end

          # @param path [String] absolute file path
          # @return [String] a file:// URL, safe for paths with spaces
          def file_url(path) = "file://#{path.split('/').map { URI.encode_uri_component(it) }.join('/')}"

          # What the dashboard shows, in figures the model can use.
          #
          # @param data [Hash] SQA::Chart::Dashboard#data
          # @return [Hash]
          def summary(data)
            meta = data[:meta]
            { name: meta[:name], as_of: meta[:asOf], window: meta[:span], last_close: meta[:last],
              day_change_pct: meta[:changePct],
              snapshot: data[:snapshot].to_h { [it[:k], it[:v]] },
              peer_performance_pct: peer_performance(data[:peers]),
              recent_patterns: recent_patterns(data[:patterns]) }
          end

          # @param rows [Array<Hash>] {t, sym, c} closes over the window
          # @return [Hash{String => Float}] each symbol's change across the window, in percent
          def peer_performance(rows)
            rows.group_by { it[:sym] }.transform_values do |closes|
              first, last = closes.minmax_by { it[:t] }.map { it[:c] }
              (((last / first) - 1) * 100).round(2)
            end
          end

          # @param patterns [Array<Hash>] {date, name, dir} candle patterns in the window
          # @return [Array<Hash>] the latest few, newest first
          def recent_patterns(patterns)
            patterns.max_by(RECENT_PATTERNS) { it[:t] }.map do |hit|
              { date: hit[:date], pattern: hit[:name], signal: hit[:dir].positive? ? "bullish" : "bearish" }
            end
          end
        end
      end
    end
  end
end
