# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/bars"

class TestRiskMetrics < Minitest::Test
  def setup
    @tool = SQA::Advisor::Tools::RiskMetrics.new
  end

  def test_execute_reports_risk_statistics_and_benchmark
    rows = Bars.daily(300)
    Bars.stub_history(@tool, { "HL" => rows, "SPY" => rows })
    result = JSON.parse(@tool.execute(symbol: "hl"))

    assert_equal "HL", result["symbol"]
    %w[annualized_volatility_pct max_drawdown_pct sharpe_ratio var_95_1day_pct suggested_stop_2x_atr].each do |key|
      assert_kind_of Numeric, result[key], key
    end
    assert_operator result["max_drawdown_pct"], :<, 0
    assert_in_delta 1.0, result.dig("benchmark", "beta"), 0.001
  end

  def test_benchmark_can_be_skipped_or_be_unavailable
    Bars.stub_history(@tool, { "HL" => Bars.daily(300) })

    refute JSON.parse(@tool.execute(symbol: "HL", benchmark: "none")).key?("benchmark")
    assert_match(/Benchmark unavailable/, JSON.parse(@tool.execute(symbol: "HL")).dig("benchmark", "note"))
  end

  def test_short_history_is_reported
    Bars.stub_history(@tool, Bars.daily(10))

    assert_match(/Insufficient price history.*10 bars/, @tool.execute(symbol: "HL"))
  end

  def test_beta_and_correlation_math
    market = [0.01, -0.02, 0.015, 0.0, 0.005]
    stock  = market.map { it * 2 }

    assert_in_delta 2.0, SQA::Advisor::RiskStats.beta(stock, market)
    assert_in_delta 1.0, SQA::Advisor::RiskStats.correlation(stock, market)
    assert_nil SQA::Advisor::RiskStats.beta(stock, [0.0] * 5)
  end

  def test_paired_returns_uses_only_shared_dates
    stock  = Bars.daily(5)
    market = Bars.daily(5, start: Date.new(2025, 1, 3))

    assert_equal 2, SQA::Advisor::RiskStats.paired_returns(stock, market).size
  end
end
