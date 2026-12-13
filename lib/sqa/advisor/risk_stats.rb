# frozen_string_literal: true

module SQA
  module Advisor
    # Risk and risk-adjusted-return statistics over oldest-first daily rows,
    # using SQA::RiskManager where it has the measure. Pure functions: no
    # store, no network.
    module RiskStats
      TRADING_DAYS   = 252
      RISK_FREE_RATE = 0.02 # annual; SQA::RiskManager's default
      ATR_PERIOD     = 14
      ATR_MULTIPLIER = 2.0

      module_function

      # @param rows [Array<Hash>] oldest-first daily rows
      # @return [Hash]
      def metrics(rows)
        closes  = rows.map { PriceStats.adjusted(it) }
        returns = daily_returns(closes)
        { from: rows.first["timestamp"], to: rows.last["timestamp"], trading_days: rows.size,
          **return_stats(closes, returns), **drawdown(rows, closes), **ratios(returns),
          **tail_risk(returns), **atr_stop(rows) }
      end

      # @return [Array<Float>] fractional day-over-day changes
      def daily_returns(closes)
        closes.each_cons(2).map { |previous, current| (current - previous) / previous }
      end

      # @return [Hash{String => Float}] date => that day's return
      def returns_by_date(rows)
        rows.each_cons(2).to_h do |previous, current|
          [current["timestamp"], (PriceStats.adjusted(current) / PriceStats.adjusted(previous)) - 1]
        end
      end

      # @return [Array<Array(Float, Float)>] [stock_return, benchmark_return] per shared date
      def paired_returns(rows, benchmark_rows)
        market = returns_by_date(benchmark_rows)
        returns_by_date(rows).filter_map { |date, value| [value, market[date]] if market.key?(date) }
      end

      # Beta and correlation from paired daily returns; nil when fewer than `min` pairs.
      def benchmark_stats(paired, min:)
        return nil if paired.size < min

        stock, market = paired.transpose
        { overlapping_days: paired.size, beta: beta(stock, market)&.round(3),
          correlation: correlation(stock, market)&.round(3) }
      end

      def beta(stock, market)
        variance = covariance(market, market)
        variance.zero? ? nil : covariance(stock, market) / variance
      end

      def correlation(stock, market)
        spread = Math.sqrt(covariance(stock, stock) * covariance(market, market))
        spread.zero? ? nil : covariance(stock, market) / spread
      end

      def covariance(left, right)
        left_mean  = left.sum / left.size
        right_mean = right.sum / right.size
        left.zip(right).sum { |a, b| (a - left_mean) * (b - right_mean) } / (left.size - 1)
      end

      def stddev(values)
        Math.sqrt(covariance(values, values))
      end

      def return_stats(closes, returns)
        total = (closes.last / closes.first) - 1
        years = returns.size.to_f / TRADING_DAYS
        { total_return_pct: pct(total), annualized_return_pct: pct(((1 + total)**(1 / years)) - 1),
          annualized_volatility_pct: pct(stddev(returns) * Math.sqrt(TRADING_DAYS)) }
      end

      def drawdown(rows, closes)
        worst = SQA::RiskManager.max_drawdown(closes)
        dates = rows.values_at(worst[:peak_idx], worst[:trough_idx]).map { it["timestamp"] }
        { max_drawdown_pct: pct(worst[:max_drawdown]), drawdown_peak_date: dates.first,
          drawdown_trough_date: dates.last }
      end

      def ratios(returns)
        { sharpe_ratio: finite(SQA::RiskManager.sharpe_ratio(returns, risk_free_rate: RISK_FREE_RATE)),
          sortino_ratio: finite(SQA::RiskManager.sortino_ratio(returns)),
          calmar_ratio: finite(SQA::RiskManager.calmar_ratio(returns)),
          risk_free_rate_assumed_pct: pct(RISK_FREE_RATE) }
      end

      # Historical 1-day 95% VaR and CVaR, as percentage losses (negative numbers).
      def tail_risk(returns)
        { var_95_1day_pct: pct(SQA::RiskManager.var(returns, confidence: 0.95)),
          cvar_95_1day_pct: pct(SQA::RiskManager.cvar(returns, confidence: 0.95)) }
      end

      # ATR(14) and a long stop ATR_MULTIPLIER ATRs below the last close.
      def atr_stop(rows)
        highs, lows, closes = %w[high_price low_price close_price].map { |col| rows.map { it[col].to_f } }
        atr = SQAI.atr(highs, lows, closes, period: ATR_PERIOD).compact.last
        atr ? stop_levels(closes.last, atr) : {}
      end

      def stop_levels(last_close, atr)
        stop = SQA::RiskManager.atr_stop_loss(current_price: last_close, atr: atr, multiplier: ATR_MULTIPLIER)
        { atr_14: atr.round(4), suggested_stop_2x_atr: stop.round(4),
          stop_distance_pct: pct((last_close - stop) / last_close) }
      end

      def finite(value)
        value.is_a?(Float) && value.finite? ? value.round(3) : nil
      end

      def pct(fraction)
        fraction && (fraction * 100).round(2)
      end
    end
  end
end
