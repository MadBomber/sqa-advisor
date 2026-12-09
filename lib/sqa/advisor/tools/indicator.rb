# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # Any TA-Lib indicator sqa-tai wraps (SQAI), computed over stored daily
      # bars. Inputs are found from each indicator method's own signature, so
      # every indicator that takes open/high/low/close/volume series works
      # without a hand-written wrapper.
      class Indicator < RubyLLM::Tool
        include PriceHistory

        # Indicator positional parameter name => price series it receives.
        SERIES = {
          open: "open_price", open_prices: "open_price", high: "high_price", low: "low_price",
          close: "close_price", close_prices: "close_price", prices: "close_price", volume: "volume"
        }.freeze

        # Names for indicators that return several series (from sqa-tai's docs).
        OUTPUTS = {
          macd: %w[macd signal histogram], macdext: %w[macd signal histogram], macdfix: %w[macd signal histogram],
          bbands: %w[upper_band middle_band lower_band], accbands: %w[upper_band middle_band lower_band],
          stoch: %w[slowk slowd], stochf: %w[fastk fastd], stochrsi: %w[fastk fastd],
          aroon: %w[aroon_down aroon_up], ht_phasor: %w[inphase quadrature], ht_sine: %w[sine lead_sine],
          mama: %w[mama fama]
        }.freeze

        MAX_COUNT     = 60
        PATTERN_DAYS  = 20

        description "Compute any of ~130 TA-Lib indicators from SQA's stored daily bars, beyond the fixed set " \
                    "in StockTechnicalAnalysis: e.g. adx, cci, willr, mfi, aroon, natr, sar, trix, ultosc, " \
                    "roc, kama, t3, linearreg_slope, ht_trendmode, and candlestick patterns (cdl_*). " \
                    "Returns the latest values with their dates. Pass indicator 'list' for every name and " \
                    "its options."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL)"
        param :indicator, desc: "Indicator name, e.g. adx, cci, willr, bbands, cdl_engulfing; or 'list'"
        param :options,
              desc: 'JSON object of indicator options, e.g. {"period": 20}; omit for defaults',
              required: false
        param :range, desc: "History window: 3mo, 6mo, 1y, 2y, 5y (default: 1y)", required: false
        param :count, desc: "How many of the latest values to return (default: 5, max: 60)", required: false

        # Indicators this tool can run, keyed by name.
        # @return [Hash{Symbol => Method}]
        def self.catalog
          @catalog ||= SQA::TAI.singleton_class.included_modules
                               .select { it.name.to_s.match?(/\ASQA::TAI::(?!Native|Help)/) }
                               .flat_map(&:public_instance_methods)
                               .to_h { [it, SQA::TAI.method(it)] }
                               .select { |_, method| runnable?(method) }
        end

        # True when every positional input is a price series this tool supplies.
        def self.runnable?(method)
          method.parameters.all? { |kind, name| !%i[req opt].include?(kind) || SERIES.key?(name) }
        end

        def execute(symbol:, indicator:, options: nil, range: "1y", count: 5)
          name = indicator.to_s.downcase.strip.to_sym
          return JSON.generate(listing) if name == :list

          method = self.class.catalog.fetch(name) { raise ArgumentError, "unknown indicator '#{name}'; use 'list'" }
          JSON.generate(compute(symbol.upcase.strip, method, parse_options(options, method), range, count))
        rescue StandardError => e
          "Error computing #{indicator} for #{symbol}: #{e.message}"
        end

        # Every runnable indicator with its option names, grouped by category.
        # @return [Hash]
        def listing
          self.class.catalog.group_by { |_, method| method.owner.name.split("::").last }
              .transform_values { |pairs| options_by_name(pairs) }
        end

        # @return [Hash{Symbol => Array<Symbol>}]
        def options_by_name(pairs)
          pairs.to_h { |name, method| [name, option_names(method)] }
        end

        # @param options [String, Hash, nil]
        # @param method [Method]
        # @return [Hash{Symbol => Numeric}]
        def parse_options(options, method)
          given   = if options.is_a?(Hash)
                      options
                    else
                      JSON.parse(options.to_s.strip.empty? ? "{}" : options.to_s)
                    end
          allowed = option_names(method)
          unknown = given.keys.map(&:to_sym) - allowed
          raise ArgumentError, "unknown option(s) #{unknown.join(', ')}; #{method.name} takes #{allowed.join(', ')}" if unknown.any?

          given.to_h { |key, value| [key.to_sym, numeric(value)] }
        end

        # @return [Array<Symbol>] the indicator's keyword options
        def option_names(method)
          method.parameters.filter_map { |kind, name| name if kind == :key }
        end

        # The latest `count` values of each output series, dated by the bar
        # they belong to (TA-Lib output is aligned to the most recent bar).
        #
        # @return [Hash]
        def latest(rows, outputs, count)
          dates = rows.map { it["timestamp"] }
          outputs.transform_values { |values| self.class.dated(values.last(count), dates) }
        end

        # Output series keyed by name; several outputs use OUTPUTS' labels.
        def self.name_outputs(name, result)
          multiple = result.first.is_a?(Array)
          return { name.to_s => result } unless multiple

          labels = OUTPUTS.fetch(name) { (1..result.size).map { "output_#{it}" } }
          labels.zip(result).to_h
        end

        # Pairs each of the latest values with the date of the bar it belongs to.
        def self.dated(values, dates)
          offset = dates.size - values.size
          values.each_with_index.map { |value, index| { date: dates[offset + index], value: value.is_a?(Float) ? value.round(4) : value } }
        end

        private

        def compute(symbol, method, options, range, count)
          rows   = price_history(symbol, range: range)
          inputs = method.parameters.filter_map { |kind, name| series(rows, name) if %i[req opt].include?(kind) }
          result = method.call(*inputs, **options)
          outputs = self.class.name_outputs(method.name, result)
          { symbol: symbol, indicator: method.name, options: options, as_of: rows.last&.fetch("timestamp"),
            bars_used: rows.size, values: latest(rows, outputs, count.to_i.clamp(1, MAX_COUNT)),
            **pattern_hits(method, rows, outputs) }
        end

        def series(rows, name)
          column = SERIES.fetch(name)
          rows.map { it[column].to_f }
        end

        # Candlestick patterns score each bar -100/0/100; list the recent bars that fired.
        def pattern_hits(method, rows, outputs)
          return {} unless method.name.start_with?("cdl_")

          hits = latest(rows, outputs, PATTERN_DAYS).values.first.reject { it[:value].to_i.zero? }
          { pattern_hits_last_20_bars: hits, signal_meaning: "100 bullish, -100 bearish" }
        end

        def numeric(value)
          return value if value.is_a?(Numeric)

          value.to_s.include?(".") ? Float(value) : Integer(value)
        end
      end
    end
  end
end
