# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # Risk and risk-adjusted-return statistics for one ticker from stored
      # daily bars (see RiskStats). Works offline from the market store, so it
      # still answers while Yahoo is rate-limiting.
      class RiskMetrics < RubyLLM::Tool
        include PriceHistory

        MIN_BARS     = 30
        NO_BENCHMARK = %w[none no false].freeze

        description "Measure a stock's risk from SQA's stored daily bars using SQA::RiskManager: " \
                    "total and annualized return, annualized volatility, maximum drawdown (with dates), " \
                    "Sharpe, Sortino and Calmar ratios, 1-day 95% Value at Risk and CVaR, beta and " \
                    "correlation against a benchmark, and a 2x ATR(14) stop level. Use it to compare " \
                    "how risky stocks are, not just how they performed."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, HL)"
        param :range, desc: "History window: 3mo, 6mo, 1y, 2y, 5y, 10y, max (default: 1y)", required: false
        param :benchmark,
              desc: "Ticker to measure beta/correlation against (default: SPY; 'none' to skip)",
              required: false

        def execute(symbol:, range: "1y", benchmark: "SPY")
          symbol = symbol.upcase.strip
          rows   = price_history(symbol, range: range)
          return "Insufficient price history for risk metrics (#{rows.size} bars; need #{MIN_BARS}+)." if rows.size < MIN_BARS

          result = { symbol: symbol, range: range, **RiskStats.metrics(rows) }
          result[:benchmark] = benchmark_comparison(rows, benchmark, range) unless skip_benchmark?(benchmark, symbol)
          JSON.generate(result)
        rescue StandardError => e
          "Error computing risk metrics for #{symbol}: #{e.message}"
        end

        # Beta and correlation of the stock's daily returns against the
        # benchmark's, over the dates both have.
        #
        # @return [Hash]
        def benchmark_comparison(rows, benchmark, range)
          ticker = benchmark.to_s.upcase.strip
          paired = RiskStats.paired_returns(rows, price_history(ticker, range: range))
          stats  = RiskStats.benchmark_stats(paired, min: MIN_BARS)
          { symbol: ticker, **(stats || { note: "Too few overlapping days with #{ticker}." }) }
        rescue StandardError => e
          { symbol: ticker, note: "Benchmark unavailable: #{e.message}" }
        end

        private

        def skip_benchmark?(benchmark, symbol)
          name = benchmark.to_s.strip
          name.empty? || NO_BENCHMARK.include?(name.downcase) || name.upcase == symbol
        end
      end
    end
  end
end
