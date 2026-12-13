# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/bars"

class TestIndicator < Minitest::Test
  Tool = SQA::Advisor::Tools::Indicator

  def setup
    @tool = Bars.stub_history(Tool.new, Bars.daily(200))
  end

  def run_tool(**args) = JSON.parse(@tool.execute(symbol: "aapl", **args))

  def test_catalog_holds_only_indicators_fed_by_price_series
    catalog = Tool.catalog

    assert_operator catalog.size, :>, 100
    assert_includes catalog.keys, :adx
    refute_includes catalog.keys, :beta # needs two price series
  end

  def test_single_output_indicator_returns_dated_latest_values
    result = run_tool(indicator: "ADX", count: 3)
    values = result.dig("values", "adx")

    assert_equal "AAPL", result["symbol"]
    assert_equal 3, values.size
    assert_equal result["as_of"], values.last["date"]
  end

  def test_multi_output_indicator_names_its_series_and_takes_options
    result = run_tool(indicator: "bbands", options: '{"period": 20}', count: 1)

    assert_equal %w[upper_band middle_band lower_band], result["values"].keys
    assert_equal({ "period" => 20 }, result["options"])
  end

  def test_candlestick_patterns_list_recent_hits
    assert run_tool(indicator: "cdl_doji").key?("pattern_hits_last_20_bars")
  end

  def test_bad_names_and_options_are_reported
    assert_match(/unknown indicator 'nope'/, @tool.execute(symbol: "AAPL", indicator: "nope"))
    assert_match(/unknown option\(s\) bogus; adx takes period/,
                 @tool.execute(symbol: "AAPL", indicator: "adx", options: '{"bogus": 1}'))
  end

  def test_list_groups_indicators_with_their_options
    listing = run_tool(indicator: "list")

    assert_equal ["period"], listing.dig("MomentumIndicators", "adx")
  end

  def test_latest_aligns_short_outputs_to_the_last_bars
    rows = Bars.daily(5)
    dated = @tool.latest(rows, { "x" => [1.0, 2.0] }, 5)["x"]

    assert_equal([rows[3]["timestamp"], rows[4]["timestamp"]], dated.map { it[:date] })
  end
end
