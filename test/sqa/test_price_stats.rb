# frozen_string_literal: true

require "test_helper"
require_relative "../support/bars"

class TestPriceStats < Minitest::Test
  Stats = SQA::Advisor::PriceStats

  def row(date, close, high: close + 1, low: close - 1, volume: 100)
    { "timestamp" => date, "close_price" => close, "adj_close_price" => close, "high_price" => high,
      "low_price" => low, "volume" => volume }
  end

  def test_summary_is_empty_without_rows
    assert_equal({}, Stats.summary([]))
  end

  def test_day_change_uses_the_last_two_closes
    change = Stats.day_change([row("2026-01-01", 100.0), row("2026-01-02", 105.0)])

    assert_equal({ previous_close: 100.0, change: 5.0, change_percent: 5.0 }, change)
    assert_equal({}, Stats.day_change([row("2026-01-02", 105.0)]))
  end

  def test_week_52_range_ignores_bars_older_than_a_year
    rows = [row("2024-12-01", 50.0, high: 500.0, low: 1.0), row("2025-06-02", 90.0, high: 120.0),
            row("2026-01-02", 100.0, low: 80.0)]
    range = Stats.week_52_range(rows)

    assert_equal 120.0, range[:week_52_high]
    assert_equal "2025-06-02", range[:week_52_high_date]
    assert_equal 80.0, range[:week_52_low]
    assert_in_delta(-16.67, range[:percent_from_52w_high])
    assert_equal 25.0, range[:percent_from_52w_low]
    assert range[:history_covers_full_year]
  end

  def test_trailing_returns_are_nil_beyond_the_stored_history
    rows    = Bars.daily(100, start: Date.new(2026, 1, 1), close: ->(i) { 100.0 + i })
    returns = Stats.trailing_returns(rows)

    assert_in_delta ((199.0 / 168.0) - 1) * 100, returns["1m"], 0.01
    assert_nil returns["6m"]
    assert_nil returns["ytd"] # history starts on Jan 1, after the Dec 31 anchor
  end

  def test_summary_reports_average_volume_over_the_last_63_bars
    rows = Bars.daily(100)

    assert_equal (rows.last(63).sum { it["volume"] } / 63).round, Stats.summary(rows)[:avg_volume_3m]
  end
end
