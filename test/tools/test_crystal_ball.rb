# frozen_string_literal: true

require_relative "../test_helper"

class TestCrystalBall < Minitest::Test
  TOOL = SQA::Advisor::Tools::CrystalBall

  # A Forecast#to_h shaped like sqa-cb's, 12 projected days from a close of 10.
  def forecast_hash(days: 12)
    dates = (1..days).map { Date.new(2027, 1, 1).next_day(it).to_s }
    { ticker: "HL", as_of: "2026-12-18", days: days, mode: :calendar, step: 5, years: 1, lookback: 21,
      recent: [{ date: "2026-12-17", close: 9.5 }, { date: "2026-12-18", close: 10.0 }],
      weight: 0.25,
      shrunk: dates.each_with_index.map { |date, i| { date: date, close: 10.0 + (0.1 * (i + 1)) } },
      ranges: dates.map { { date: it, low: 9.0, high: 12.0 } },
      backtest: { forecasts: 250, checks: 5000, hit_rate: 43.1, skill: -38.0, weight: 0.25, shrunk_skill: -14.5,
                  level: 0.8, coverage: { held: 74.7, trials: 4600 },
                  leads: [{ lead: 1, typical_miss: 3.2 }, { lead: days, typical_miss: 20.0 }] },
      outlook: { most_likely: "Mild down", probabilities: { "Flat" => 0.2 } },
      trends: [{ label: "1y-10d", source_from: "2025-12-05", source_to: "2026-01-06", change_pct: 32.4, bars: [] }],
      envelope: {} }
  end

  def test_execute_refreshes_then_summarizes_the_forecast
    tool = TOOL.new
    refreshed = []
    tool.define_singleton_method(:refresh_prices) { |symbol| refreshed << symbol }
    received = nil
    fake = Struct.new(:data) { def to_h = data }.new(forecast_hash)
    build = lambda do |ticker, **options|
      received = [ticker, options]
      fake
    end

    result = SQA::CB.stub(:forecast, build) { JSON.parse(tool.execute(symbol: " hl ", days: "12", years: 2)) }

    assert_equal ["HL"], refreshed
    assert_equal "HL", received[0]
    assert_equal({ days: 12, mode: :calendar, years: 2 }, received[1].except(:market))
    assert_same tool.market_store, received[1][:market]
    assert_equal "HL", result["symbol"]
    assert_in_delta 12.0, result.dig("projection", "change_pct")
    assert_match(/not a prediction/, result["caveat"])
  end

  def test_execute_reports_errors_as_text
    tool = TOOL.new
    tool.define_singleton_method(:refresh_prices) { |_| raise SQA::DataFetchError, "offline" }

    assert_match(/Error running the crystal ball for HL: unknown mode 'tea leaves'/,
                 tool.execute(symbol: "HL", mode: "tea leaves"))
  end

  def test_settings
    assert_equal({ days: 21, mode: :calendar, years: 1 }, TOOL.settings(21, "", 1))
    assert_equal({ days: 5, mode: :similar, years: 3 }, TOOL.settings("5", " Similar ", "3"))
    assert_raises(ArgumentError) { TOOL.settings("x", "calendar", 1) }
  end

  def test_summary_keeps_the_headline_numbers_and_drops_the_bars
    summary = TOOL.summary(forecast_hash)

    assert_in_delta 10.0, summary[:start_close]
    assert_equal [{ label: "1y-10d", source_from: "2025-12-05", source_to: "2026-01-06", change_pct: 32.4 }],
                 summary[:source_windows]
    assert_equal({ forecasts: 250, direction_hit_rate_pct: 43.1, skill_vs_no_change_pct: -38.0,
                   shrunk_skill_pct: -14.5, range_held_pct: 74.7, typical_miss_pct: 20.0 }, summary[:backtest])
    assert_equal "Mild down", summary.dig(:outlook, :most_likely)
    refute summary.key?(:envelope)
  end

  def test_projection_checkpoints_are_days_five_ten_and_the_last
    projection = TOOL.summary(forecast_hash)[:projection]

    assert_equal([5, 10, 12], projection[:checkpoints].map { it[:day] })
    assert_in_delta 11.2, projection[:end_close]
    assert_in_delta 0.8, projection[:range_level]
    assert_equal({ date: "2027-01-06", close: 10.5, low: 9.0, high: 12.0, day: 5 }, projection[:checkpoints].first)
  end

  def test_short_projections_have_only_the_days_they_reach
    assert_equal([3], TOOL.summary(forecast_hash(days: 3))[:projection][:checkpoints].map { it[:day] })
  end

  def test_percent_change
    assert_in_delta 10.0, TOOL.percent_change(10.0, 11.0)
    assert_nil TOOL.percent_change(0, 11.0)
  end

  def test_registered_with_the_agent
    assert_includes SQA::Advisor::Team::TOOLS, TOOL
  end
end
