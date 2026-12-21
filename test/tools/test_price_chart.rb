# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/bars"

class TestPriceChart < Minitest::Test
  Tool = SQA::Advisor::Tools::PriceChart

  # Writes the spec as JSON so tests need neither vl-convert nor a real PNG.
  class FakeRenderer
    attr_reader :spec

    def render(spec, path)
      @spec = spec
      File.write(path, JSON.generate(spec))
      path
    end
  end

  def setup
    @chart_dir = Dir.mktmpdir("sqa-advisor-charts")
    @renderer  = FakeRenderer.new
    @tool      = tool
    store = SQA::Store.market
    store.save_stock(ticker: "chrt", source: :yahoo_finance, name: "Chart Test Corp")
    store.save_prices("chrt", Bars.daily(300))
  end

  def teardown
    SQA::Store.market.delete_stock("chrt")
    FileUtils.remove_entry(@chart_dir)
  end

  def tool
    renderer  = @renderer
    chart_dir = @chart_dir
    Tool.new.tap do |t|
      t.define_singleton_method(:refresh_prices) { |_symbol| nil }
      t.define_singleton_method(:renderer) { renderer }
      t.define_singleton_method(:chart_dir) { |_env = ENV| chart_dir }
    end
  end

  def test_execute_saves_chart_and_returns_markdown_and_summary
    result = JSON.parse(@tool.execute(symbol: "chrt", range: "3mo"))

    assert_equal "CHRT", result["symbol"]
    assert File.file?(result["chart"])
    assert_equal "![CHRT 3mo price chart](#{result['chart']})", result["markdown"]
    assert_operator result["bars"], :>, 50
    assert_equal ['SMA 20', 'SMA 50'], result["moving_averages"].keys
    assert_equal "Chart Test Corp", @renderer.spec.dig("title", "subtitle").split("  ·  ").first
  end

  def test_indicators_get_panels_and_their_latest_values
    result = JSON.parse(@tool.execute(symbol: "chrt", range: "3mo", indicators: "bbands,rsi,macd"))

    assert_equal 4, @renderer.spec["vconcat"].size
    assert_includes result["indicators"].keys, "RSI 14"
    assert_includes result["indicators"].keys, "BB 20 upper"
    refute_nil result["indicators"]["MACD signal"]
  end

  def test_no_indicators_leaves_them_out_and_bad_names_come_back_as_text
    refute JSON.parse(@tool.execute(symbol: "chrt")).key?("indicators")
    assert_match(/unknown indicator "foo"/, @tool.execute(symbol: "chrt", indicators: "foo"))
  end

  def test_line_chart_without_averages
    result = JSON.parse(@tool.execute(symbol: "CHRT", range: "1y", type: "line", sma: "none"))

    assert_empty result["moving_averages"]
    assert_equal(["line"], @renderer.spec["vconcat"][0]["layer"].map { it.dig("mark", "type") })
  end

  def test_max_range_spans_stored_history
    assert_equal 299, @tool.chart_days("chrt", "max")
  end

  def test_errors_come_back_as_text
    assert_match(/Error charting ZZZZ: no price history/, @tool.execute(symbol: "zzzz"))
    assert_match(/unknown chart type 'pie'/, @tool.execute(symbol: "chrt", type: "pie"))
    assert_match(/unknown range/, @tool.execute(symbol: "chrt", range: "7w"))
  end

  def test_sma_periods_parsing
    assert_equal [20, 50], Tool.sma_periods("20, 50")
    assert_equal [10], Tool.sma_periods([10])
    assert_empty Tool.sma_periods("none")
    assert_empty Tool.sma_periods(nil)
  end

  def test_chart_type_defaults_to_candle
    assert_equal :candle, Tool.chart_type(nil)
    assert_equal :line, Tool.chart_type(" LINE ")
  end

  def test_summary_math
    records = [
      { "date" => "2026-01-02", "high" => 11.0, "low" => 9.0, "close" => 10.0, "SMA 2" => nil },
      { "date" => "2026-01-05", "high" => 13.0, "low" => 8.0, "close" => 12.0, "SMA 2" => 11.0 }
    ]
    summary = Tool.summary(records, [2])

    assert_in_delta 20.0, summary[:change_pct]
    assert_in_delta 13.0, summary[:period_high]
    assert_in_delta 8.0, summary[:period_low]
    assert_in_delta 9.09, summary[:moving_averages]["SMA 2"][:close_vs_pct]
  end

  def test_chart_path_is_named_for_symbol_and_range
    path = @tool.chart_path("IBM", "6mo", Time.new(2026, 12, 11, 9, 30, 0))

    assert_equal File.join(File.expand_path(@chart_dir), "ibm-6mo-20261211-093000.png"), path
  end

  def test_default_chart_dir_honors_env
    assert_equal "/x/charts", Tool.new.chart_dir({ "SQA_ADVISOR_CHART_DIR" => "/x/charts" })
    assert_match(/sqa-advisor-charts\z/, Tool.new.chart_dir({}))
  end
end
