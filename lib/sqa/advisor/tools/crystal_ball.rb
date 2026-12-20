# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # sqa-cb's "crystal ball": projects a stock's daily prices forward by
      # replaying the moves it made around the same date in past years, then
      # scores that replay against what happened over the last 250 trading
      # days and turns it into odds over five outcomes with sqa-bi.
      #
      # Reads prices only from SQA's market store, refreshed first as the
      # other price tools do. Returns a summary, not the trend-by-trend bars.
      class CrystalBall < RubyLLM::Tool
        include PriceHistory

        MODES       = %w[calendar similar].freeze
        CHECKPOINTS = [5, 10].freeze # trading days ahead reported besides the last
        CAVEAT      = "A replay of how this stock moved around this date in past years, not a prediction. " \
                      "Read the backtest first: skill below 0 means the replay did worse than assuming the " \
                      "price stays put, and weight near 0 means the projection is shrunk almost to no change."

        description "Crystal ball (sqa-cb): project a stock's price forward a number of trading days by " \
                    "replaying the day-over-day moves it made around the same date in past years " \
                    "(mode calendar) or in the past stretches most like its latest days (mode similar). " \
                    "Returns the projection shrunk toward no change by how much the replay has been worth, " \
                    "an 80% range for the closing price, the source windows and their moves, a backtest " \
                    "over the last 250 trading days (direction hit rate, skill versus assuming no change, " \
                    "how often the range held), and Bayesian odds of five outcomes (strong/mild down, " \
                    "flat, mild/strong up) with a held-out check. It is a replay of history, not a " \
                    "forecast: always report the backtest beside the projection."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, HL)"
        param :days, desc: "Trading days to project forward (default: 21, about a month)", required: false
        param :mode, desc: "calendar (same date in past years, default) or similar (most alike recent stretches)",
                     required: false
        param :years, desc: "Past years to replay (calendar) or search (similar); default 1", required: false

        # @return [String] JSON summary of the projection, backtest and outlook
        def execute(symbol:, days: 21, mode: "calendar", years: 1)
          ticker = symbol.to_s.upcase.strip
          fresh_price(ticker)
          forecast = SQA::CB.forecast(ticker, market: market_store, **self.class.settings(days, mode, years))
          JSON.generate(self.class.summary(forecast.to_h))
        rescue StandardError => e
          "Error running the crystal ball for #{ticker}: #{e.message}"
        end

        # Brings the stored bars up to date; a failure leaves the stored ones.
        #
        # @return [Boolean] true when the refresh succeeded
        def fresh_price(symbol)
          refresh_prices(symbol)
          true
        rescue StandardError
          false
        end

        class << self
          # @param days [Integer, String]
          # @param mode [String] calendar or similar; blank means calendar
          # @param years [Integer, String]
          # @return [Hash] days:, mode:, years: for SQA::CB.forecast
          # @raise [ArgumentError] on a bad number or mode
          def settings(days, mode, years)
            name = mode.to_s.strip.downcase
            name = MODES.first if name.empty?
            raise ArgumentError, "unknown mode '#{mode}'; use #{MODES.join(' or ')}" unless MODES.include?(name)

            { days: Integer(days), mode: name.to_sym, years: Integer(years) }
          end

          # The parts of SQA::CB::Forecast#to_h worth a model's attention.
          #
          # @param data [Hash] Forecast#to_h
          # @return [Hash]
          def summary(data)
            start = data[:recent].last
            { symbol: data[:ticker], as_of: data[:as_of], start_close: start[:close], days: data[:days],
              mode: data[:mode], years: data[:years], projection: projection(data, start[:close]),
              source_windows: data[:trends].map { it.slice(:label, :source_from, :source_to, :change_pct) },
              backtest: backtest(data[:backtest]), outlook: data[:outlook], caveat: CAVEAT }
          end

          # The shrunk close at the checkpoints and the last day, each with its range.
          #
          # @return [Hash]
          def projection(data, start_close)
            closes = data[:shrunk].zip(data[:ranges]).map do |bar, range|
              { date: bar[:date], close: bar[:close], low: range[:low], high: range[:high] }
            end
            final = closes.last
            { weight_kept: data[:weight], end_date: final[:date], end_close: final[:close],
              change_pct: percent_change(start_close, final[:close]), range_level: data.dig(:backtest, :level),
              checkpoints: checkpoints(closes) }
          end

          # @param closes [Array<Hash>] one per projected day
          # @return [Array<Hash>] day 5, day 10 and the last day, those that exist
          def checkpoints(closes)
            (CHECKPOINTS.map { it - 1 } << (closes.size - 1)).uniq.filter_map do |index|
              closes[index]&.merge(day: index + 1)
            end
          end

          # @param result [Hash] Backtest#to_h
          # @return [Hash] the headline scores, percentages labeled
          def backtest(result)
            { forecasts: result[:forecasts], direction_hit_rate_pct: result[:hit_rate],
              skill_vs_no_change_pct: result[:skill], shrunk_skill_pct: result[:shrunk_skill],
              range_held_pct: result.dig(:coverage, :held),
              typical_miss_pct: result[:leads].last&.fetch(:typical_miss) }
          end

          # @return [Float, nil] percent change, two decimals
          def percent_change(from, to) = from&.positive? && to ? (((to / from) - 1) * 100).round(2) : nil
        end
      end
    end
  end
end
