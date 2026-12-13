# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockTechnicalAnalysis < RubyLLM::Tool
        include PriceHistory

        MIN_BARS = 35

        # Stored columns read into numeric series, in the order execute unpacks them.
        PRICE_SERIES = %w[close_price high_price low_price volume].freeze

        # RSI value range => label; the first covering range wins.
        RSI_LABELS = {
          (0...30) => "oversold", (30...50) => "below_midline",
          (50..70) => "above_midline", (70..100) => "overbought"
        }.freeze

        # RSI value range => the trend SQA::Strategy::RSI expects.
        RSI_TRENDS = { (0...30) => :over_sold, (70..100) => :over_bought }.freeze

        # Sign of a comparison (fast vs slow, buys vs sells) => vote.
        VOTES = { 1 => :buy, -1 => :sell }.freeze

        DISCLAIMER = "Technical analysis is for informational purposes only, not financial advice."

        # The MACD line against its signal line over the last two bars.
        MacdCrossover = Data.define(:prev_macd, :prev_signal, :curr_macd, :curr_signal) do
          # @param macd_line [Array<Float, nil>, nil]
          # @param signal_line [Array<Float, nil>, nil]
          # @return [String] the crossover label, "insufficient_data" or "unknown"
          def self.signal(macd_line, signal_line)
            return "insufficient_data" if macd_line.nil? || signal_line.nil? || macd_line.size < 2

            prev_macd, curr_macd, prev_signal, curr_signal = *macd_line.values_at(-2, -1), *signal_line.values_at(-2, -1)
            return "unknown" if [prev_macd, curr_macd, prev_signal, curr_signal].any?(&:nil?)

            new(prev_macd:, prev_signal:, curr_macd:, curr_signal:).label
          end

          # @return [String] "bullish_crossover", "bearish_crossover", "bullish" or "bearish"
          def label
            above = curr_macd > curr_signal
            if prev_macd <= prev_signal && above
              "bullish_crossover"
            elsif prev_macd >= prev_signal && curr_macd < curr_signal
              "bearish_crossover"
            else
              above ? "bullish" : "bearish"
            end
          end
        end

        description "Perform comprehensive technical analysis on a stock using SQA + TA-Lib " \
                    "(150+ indicators). Returns RSI, SMA, EMA, MACD, Bollinger Bands, ATR, " \
                    "Stochastic, OBV, market regime detection, strategy signals (RSI/MACD/SMA), " \
                    "and an AI-synthesized short-term prediction. Daily bars come from the local " \
                    "SQA market store; `as_of` is the date of the latest bar used. Also returns " \
                    "price_statistics: last close, 52-week high/low and distance from each, average " \
                    "volume, and 1m/3m/6m/YTD/1y returns."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"
        param :range,
              desc: "Historical data range: 1mo, 3mo, 6mo, 1y (default: 6mo)",
              required: false

        def execute(symbol:, range: "6mo")
          symbol = symbol.upcase.strip
          year   = price_history(symbol, range: at_least_a_year(range))
          rows   = within_range(year, range)
          return "Insufficient price history for technical analysis (#{rows.size} bars; need #{MIN_BARS}+)." if rows.size < MIN_BARS

          JSON.generate(analysis(symbol, rows).merge(price_statistics: PriceStats.summary(year)))
        rescue StandardError => e
          "Error performing technical analysis for #{symbol}: #{e.message}"
        end

        private

        # @param symbol [String]
        # @param rows [Array<Hash>] stored daily rows, oldest first
        # @return [Hash] the tool's JSON payload
        def analysis(symbol, rows)
          closes, highs, lows, volumes = price_columns(rows)
          indicators = compute_indicators(closes, highs, lows, volumes)
          regime     = compute_regime(closes)
          signals    = compute_signals(closes, indicators)

          { symbol: symbol, as_of: rows.last["timestamp"], current_price: closes.last&.round(4),
            data_points: closes.length, indicators: indicators, market_regime: regime, strategy_signals: signals,
            prediction: llm_predict(symbol, indicators, regime, signals), disclaimer: DISCLAIMER }
        end

        # @param rows [Array<Hash>] stored daily rows, oldest first
        # @return [Array<Array<Float>>] closes, highs, lows, volumes
        def price_columns(rows)
          PRICE_SERIES.map { column_values(rows, it) }
        end

        # @param rows [Array<Hash>]
        # @param column [String]
        # @return [Array<Float>]
        def column_values(rows, column) = rows.map { it[column].to_f }

        def compute_indicators(closes, highs, lows, volumes)
          [
            compute_rsi(closes),
            compute_moving_averages(closes),
            compute_macd_indicators(closes),
            compute_bollinger(closes),
            compute_atr_stoch(highs, lows, closes),
            compute_volume_indicators(closes, volumes)
          ].reduce(:merge).compact
        rescue StandardError => e
          { error: "Indicator computation failed: #{e.message}" }
        end

        def compute_rsi(closes)
          rsi_val = SQAI.rsi(closes, period: 14).last&.round(2)
          { rsi_14: rsi_val, rsi_signal: rsi_label(rsi_val) }
        end

        def compute_moving_averages(closes)
          sma_20 = SQAI.sma(closes, period: 20).last&.round(4)
          sma_50 = closes.length >= 50 ? SQAI.sma(closes, period: 50).last&.round(4) : nil
          price  = closes.last
          {
            sma_20: sma_20,
            sma_50: sma_50,
            ema_12: SQAI.ema(closes, period: 12).last&.round(4),
            ema_26: SQAI.ema(closes, period: 26).last&.round(4),
            price_vs_sma_20: relative_position(price, sma_20),
            price_vs_sma_50: relative_position(price, sma_50)
          }
        end

        # @return [String, nil] "above" / "below" the level, nil when either is missing
        def relative_position(price, level)
          return nil unless price && level

          price >= level ? "above" : "below"
        end

        def compute_macd_indicators(closes)
          macd_line, signal_line, histogram = SQAI.macd(closes)
          {
            macd: macd_line.last&.round(4),
            macd_signal_line: signal_line.last&.round(4),
            macd_histogram: histogram.last&.round(4),
            macd_crossover: macd_crossover_signal(macd_line, signal_line)
          }
        end

        def compute_bollinger(closes)
          upper_band, middle_band, lower_band = SQAI.bbands(closes, period: 20)
          bb_upper  = upper_band.last&.round(4)
          bb_middle = middle_band.last&.round(4)
          bb_lower  = lower_band.last&.round(4)
          bb_width  = if bb_upper && bb_lower && bb_middle && !bb_middle.zero?
                        ((bb_upper - bb_lower) / bb_middle * 100).round(2)
                      end
          {
            bb_upper: bb_upper,
            bb_middle: bb_middle,
            bb_lower: bb_lower,
            bb_bandwidth_pct: bb_width,
            bb_position: bb_position(closes.last, bb_upper, bb_lower)
          }
        end

        def compute_atr_stoch(highs, lows, closes)
          atr_arr = highs.length >= 14 ? SQAI.atr(highs, lows, closes, period: 14) : nil
          stoch_k_arr, stoch_d_arr = SQAI.stoch(highs, lows, closes)
          stoch_k = stoch_k_arr.last&.round(2)
          stoch_d = stoch_d_arr.last&.round(2)
          {
            atr_14: atr_arr&.last&.round(4),
            stoch_k: stoch_k,
            stoch_d: stoch_d,
            stoch_signal: stoch_signal(stoch_k, stoch_d)
          }
        end

        def compute_volume_indicators(closes, volumes)
          obv = volumes.empty? ? nil : SQAI.obv(closes, volumes)
          {
            obv: obv&.last&.round(0),
            volume_trend: volume_trend(volumes),
            price_change_5d_pct: price_change(closes, 5),
            price_change_20d_pct: price_change(closes, 20)
          }
        end

        # 5-day average volume against the 20-day average, with a 10% dead band.
        #
        # @param volumes [Array<Float>]
        # @return [String] "increasing", "decreasing" or "stable"
        def volume_trend(volumes)
          recent   = volumes.last(5).sum / 5.0
          baseline = volumes.last(20).sum / 20.0
          if recent > baseline * 1.1
            "increasing"
          elsif recent < baseline * 0.9
            "decreasing"
          else
            "stable"
          end
        end

        def compute_regime(closes)
          trend = SQA::MarketRegime.detect_trend_with_score(closes)
          vol   = SQA::MarketRegime.detect_volatility_with_score(closes)
          str   = SQA::MarketRegime.detect_strength_with_score(closes)

          {
            trend: trend[:type],
            trend_score: trend[:score]&.round(2),
            volatility: vol[:type],
            volatility_score: vol[:score]&.round(2),
            strength: str[:type],
            strength_score: str[:score]&.round(2)
          }
        rescue StandardError => e
          { error: "Regime detection failed: #{e.message}" }
        end

        def compute_signals(closes, indicators)
          votes = {
            rsi_strategy: rsi_strategy_signal(indicators[:rsi_14]),
            macd_strategy: SQA::Strategy::MACD.trade(Struct.new(:prices).new(closes)),
            sma_strategy: vote(indicators[:sma_20], indicators[:sma_50])
          }
          tally = votes.values
          votes.merge(consensus: vote(tally.count(:buy), tally.count(:sell)))
        rescue StandardError => e
          { error: "Strategy signal computation failed: #{e.message}" }
        end

        # @param rsi [Float, nil]
        # @return [Symbol] SQA::Strategy::RSI's vote
        def rsi_strategy_signal(rsi)
          trend = zone_label(RSI_TRENDS, rsi, :neutral)
          SQA::Strategy::RSI.trade(Struct.new(:rsi).new({ trend: trend }))
        end

        # :buy when left is greater, :sell when smaller, :hold when equal or either is missing.
        # Votes fast SMA vs slow SMA, and buy votes vs sell votes for the consensus.
        #
        # @param left [Numeric, nil]
        # @param right [Numeric, nil]
        # @return [Symbol]
        def vote(left, right)
          return :hold unless left && right

          VOTES.fetch(left <=> right, :hold)
        end

        def llm_predict(symbol, indicators, regime, signals)
          prompt = <<~PROMPT
            You are a professional technical analyst. Based on the data below for #{symbol}, provide a short-term (5–10 trading day) prediction.

            Technical Indicators:
            #{JSON.generate(indicators)}

            Market Regime:
            #{JSON.generate(regime)}

            Strategy Signals (RSI/MACD/SMA):
            #{JSON.generate(signals)}

            Respond with ONLY a valid JSON object (no markdown, no text outside JSON):
            {
              "direction": "Bullish" | "Bearish" | "Neutral",
              "confidence": "High" | "Medium" | "Low",
              "key_signals": ["signal 1", "signal 2", "signal 3"],
              "reasoning": "one sentence summary"
            }
          PROMPT

          predictor = RubyLLM.chat(model: "claude-haiku-4-5-20251001")
          response  = predictor.ask(prompt)

          json_text = response.content.match(/\{.*\}/m)&.[](0)
          if json_text
            JSON.parse(json_text)
          else
            { direction: "Neutral", confidence: "Low",
              reasoning: "Unable to parse prediction." }
          end
        rescue StandardError
          { direction: "Neutral", confidence: "Low", reasoning: "Prediction unavailable." }
        end

        def rsi_label(rsi) = zone_label(RSI_LABELS, rsi, "unknown")

        # @param zones [Hash{Range => Object}] checked in order
        # @param value [Numeric, nil]
        # @param fallback [Object] returned when no zone covers value (or value is nil)
        # @return [Object] the label of the first zone covering value
        def zone_label(zones, value, fallback)
          zones.find { |zone, _label| zone.cover?(value) }&.last || fallback
        end

        def macd_crossover_signal(macd_line, signal_line) = MacdCrossover.signal(macd_line, signal_line)

        def bb_position(price, upper, lower)
          return "unknown" unless price && upper && lower

          range = upper - lower
          return "unknown" if range.zero?

          pct = (price - lower) / range * 100
          if pct > 80
            "near_upper_band"
          elsif pct < 20
            "near_lower_band"
          else
            "mid_band"
          end
        end

        def stoch_signal(pct_k, pct_d)
          return "unknown" unless pct_k && pct_d

          if pct_k < 20 && pct_d < 20
            "oversold"
          elsif pct_k > 80 && pct_d > 80
            "overbought"
          elsif pct_k > pct_d
            "bullish_crossover"
          else
            "bearish"
          end
        end

        def price_change(closes, days)
          back = days + 1
          return nil if closes.length < back

          base = closes[-back]
          ((closes.last - base) / base * 100).round(2)
        rescue StandardError
          nil
        end
      end
    end
  end
end
