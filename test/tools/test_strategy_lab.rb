# frozen_string_literal: true

require_relative "../test_helper"

class TestIterationBudget < Minitest::Test
  def setup
    @budget = SQA::Advisor::IterationBudget.new(limit: 2)
  end

  def test_allows_until_the_limit_then_refuses
    assert_nil @budget.refusal(:a)
    @budget.spend(:a)
    @budget.spend(:b)

    assert_equal 0, @budget.remaining
    assert_match(/budget of 2/, @budget.refusal(:c))
    assert_equal "Strategy evaluations used in this request: 2 of 2.", @budget.status
  end

  def test_refuses_an_identical_repeat_even_with_budget_left
    @budget.spend(:a)

    assert_match(/already ran/, @budget.refusal(:a))
    assert_nil @budget.refusal(:b)
  end

  def test_reset_restores_the_budget
    @budget.spend(:a).spend(:b).reset

    assert_equal 2, @budget.remaining
    assert_nil @budget.refusal(:a)
  end
end

class TestStrategyLab < Minitest::Test
  Tool = SQA::Advisor::Tools::StrategyLab

  def setup
    Tool.budget.reset
    @tool = Tool.new
    rows = self.class.rows
    @tool.define_singleton_method(:price_history) { |*_args, **_opts| rows }
  end

  # Deterministic stored-shape rows: 900 weekday bars of a drifting random walk.
  def self.rows
    @rows ||= begin
      rng   = Random.new(7)
      price = 100.0
      trend = 0.0
      day   = Date.new(2020, 1, 2)
      rows  = []
      while rows.size < 900
        unless day.saturday? || day.sunday?
          trend = (0.97 * trend) + (0.0006 * (rng.rand - 0.5))
          open  = price * (1 + (0.004 * (rng.rand - 0.5)))
          price = open * (1 + trend + (0.02 * (rng.rand - 0.5)))
          rows << { "timestamp" => day.iso8601, "open_price" => open, "high_price" => [open, price].max * 1.004,
                    "low_price" => [open, price].min * 0.996, "close_price" => price, "adj_close_price" => price * 0.5,
                    "volume" => 1_000 }
        end
        day += 1
      end
      rows
    end
  end

  def request(params: nil, fee_pct: nil) = Tool::Request.new(symbol: " test ", strategy: "SMA_cross", params:, fee_pct:)

  def test_request_normalizes_symbol_and_finds_the_spec
    assert_equal "TEST", request.symbol
    assert_same Tool::STRATEGIES["sma_cross"], request.spec
    assert_nil Tool::Request.new(symbol: "X", strategy: "astrology").spec
  end

  def test_request_current_parses_params
    assert_equal [20, 60], request.current
    assert_equal [10, 50], request(params: " 10, 50 ").current
    assert_raises(ArgumentError) { request(params: "10").current }
    assert_raises(ArgumentError) { request(params: "ten,50").current }
  end

  def test_request_fee_converts_percent_to_fraction
    assert_nil request.fee
    assert_in_delta 0.002, request(fee_pct: "0.2").fee
  end

  def test_request_lab_options_and_signature
    options = request(params: "10,50", fee_pct: "0.2").lab_options

    assert_equal [10, 50], options[:current]
    assert_in_delta 0.002, options[:fee]
    assert_equal "TEST", options[:symbol]
    assert_equal ["TEST", "SMA_cross", [20, 60], "10y", nil], request.signature
  end

  def test_bars_from_rows_builds_bars_on_the_adjusted_basis
    rows = [
      { "timestamp" => "2024-01-02", "open_price" => 100.0, "high_price" => 102.0, "low_price" => 99.0,
        "close_price" => 100.0, "adj_close_price" => 50.0 },
      { "timestamp" => "2024-01-04", "open_price" => 104.0, "high_price" => 106.0, "low_price" => 103.0,
        "close_price" => 104.0, "adj_close_price" => nil }
    ]
    bars = @tool.send(:bars_from_rows, rows)

    assert_equal [Date.new(2024, 1, 2), Date.new(2024, 1, 4)], bars.dates
    assert_equal [50.0, 104.0], bars.closes
    assert_equal [51.0, 106.0], bars.highs
    assert_nil @tool.send(:bars_from_rows, rows.first(1))
  end

  def test_execute_returns_a_validated_report_and_spends_budget
    report = @tool.execute(symbol: "test", strategy: "sma_cross", params: "10,60", range: "5y")

    assert_match(/\A# sma_cross on TEST/, report)
    assert_match(/buy-and-hold/, report.lines.reject { |line| line.strip.empty? }[2])
    assert_match(/## Verdict: (PASS|CAUTION|FAIL)/, report)
    assert_match(/fast=10, slow=60/, report)
    assert_match(/used in this request: 1 of/, report)
  end

  def test_execute_refuses_a_repeat_and_unknown_strategies
    @tool.execute(symbol: "TEST", strategy: "breakout")

    assert_match(/already ran/, @tool.execute(symbol: "TEST", strategy: "breakout"))
    assert_match(/Unknown strategy/, @tool.execute(symbol: "TEST", strategy: "astrology"))
    assert_equal 1, Tool.budget.used
  end

  def test_execute_reports_errors_and_short_history_without_spending
    assert_match(/Error evaluating/, @tool.execute(symbol: "TEST", strategy: "sma_cross", params: "x"))

    @tool.define_singleton_method(:price_history) { |*_args, **_opts| [] }

    assert_match(/Not enough daily history/, @tool.execute(symbol: "TEST", strategy: "sma_cross"))
    assert_equal 0, Tool.budget.used
  end

  def test_agent_registers_the_tool_and_prompt_carries_the_rules
    assert_includes SQA::Advisor::Team::TOOLS, Tool
    forecaster = File.read(File.join(SQA::Advisor::Team::PROMPTS_DIR, "forecaster.md"))
    assert_match(/compares it with buy-and-hold/, forecaster)
    assert_match(/do not re-run/, forecaster)
  end
end
