# frozen_string_literal: true

require "test_helper"

class TestFailureGuard < Minitest::Test
  Guard = SQA::Advisor::FailureGuard
  RATE_LIMITED = "Error fetching stock price for HL: Failed to obtain Yahoo Finance crumb: Too Many Requests"

  def guard(limit: 6, total_limit: 12)
    @now = 0.0
    Guard.new(limit: limit, total_limit: total_limit, clock: -> { @now })
  end

  # --- error_text ----------------------------------------------------------

  def test_error_text_recognizes_tool_error_shapes
    assert_equal RATE_LIMITED, Guard.error_text(RATE_LIMITED)
    assert_equal "boom", Guard.error_text('{"error":"boom"}')
    assert_equal "bad args", Guard.error_text({ error: "bad args" })
    assert_equal "Currency conversion error: x", Guard.error_text("Currency conversion error: x")
  end

  def test_error_text_is_nil_for_success
    assert_nil Guard.error_text('{"price":5.1}')
    assert_nil Guard.error_text("Errors are discussed in the report") # prose, not "Error ..."
  end

  # --- refusal rules -------------------------------------------------------

  def test_runs_and_returns_result_when_nothing_failed
    assert_equal "ok", guard.run([:a], "Src") { "ok" }
  end

  def test_same_failed_call_is_not_repeated
    g     = guard
    calls = 0
    2.times do
      g.run([:price, "HL"], "Src") do
        calls += 1
        "Error: nope"
      end
    end

    assert_equal 1, calls
    assert_match(/already failed/, g.refusal([:price, "HL"], "Src"))
    assert_nil g.refusal([:price, "SLV"], "Src")
  end

  def test_rate_limit_closes_the_whole_source
    g = guard
    g.record([:price, "HL"], "Yahoo Finance", RATE_LIMITED)

    assert_match(/Yahoo Finance is rate-limiting.*120s/, g.refusal([:info, "SLV"], "Yahoo Finance"))
    assert_nil g.refusal([:info, "SLV"], "Wikipedia")
  end

  def test_cooldown_survives_reset_and_expires
    g = guard
    g.record([:price, "HL"], "Yahoo Finance", RATE_LIMITED)
    g.reset
    assert_match(/rate-limiting/, g.refusal([:price, "HL"], "Yahoo Finance"))

    @now += Guard::COOLDOWN + 1
    assert_nil g.refusal([:price, "HL"], "Yahoo Finance")
  end

  def test_source_limit_closes_only_that_source
    g = guard(limit: 2)
    g.record([:a], "Yahoo Finance", "Error: x")
    g.record([:b], "Yahoo Finance", "Error: y")

    assert_match(/2 Yahoo Finance calls have already failed/, g.refusal([:c], "Yahoo Finance"))
    assert_nil g.refusal([:wiki], "Wikipedia")
    assert_nil g.reset.refusal([:c], "Yahoo Finance")
  end

  def test_total_limit_stops_all_calls_until_reset
    g = guard(limit: 5, total_limit: 2)
    g.record([:a], "A", "Error: x")
    g.record([:b], "B", "Error: y")

    assert_match(/2 tool calls have already failed/, g.refusal([:c], "C"))
    assert_equal 2, g.failures
    assert_equal 1, g.failures("A")
    assert_nil g.reset.refusal([:c], "C")
  end

  def test_refusals_do_not_count_as_failures
    g = guard(limit: 1)
    g.record([:a], "A", "Refused: whatever.")
    assert_equal 0, g.failures
  end

  # --- GuardedTool ---------------------------------------------------------

  class FlakyTool < RubyLLM::Tool
    description "Always rate-limited"
    param :symbol, desc: "Ticker"

    attr_reader :calls

    def execute(symbol:)
      @calls = calls.to_i + 1
      "Error fetching data for #{symbol}: Too Many Requests"
    end
  end

  def test_guarded_tool_stops_the_retry_loop
    tool = SQA::Advisor::GuardedTool.wrap(FlakyTool.new, guard)
    results = Array.new(10) { tool.call(symbol: "HL") }

    assert_equal 1, tool.calls
    assert_match(/Too Many Requests/, results.first)
    assert(results.drop(1).all? { |r| r.start_with?("Refused:") })
  end

  def test_guarded_tool_keeps_argument_validation
    tool = SQA::Advisor::GuardedTool.wrap(FlakyTool.new, guard)
    assert_match(/Invalid tool arguments/, tool.call.to_s)
  end

  def test_tools_with_a_source_chain_count_their_own_failures
    assert_equal "Balance Sheet", SQA::Advisor::GuardedTool.source_for(SQA::Advisor::Tools::BalanceSheet)
    assert_equal "Income Statement", SQA::Advisor::GuardedTool.source_for(SQA::Advisor::Tools::IncomeStatement)
    assert_equal "Calculator", SQA::Advisor::GuardedTool.source_for(SQA::Advisor::Tools::Calculator)
  end
end
