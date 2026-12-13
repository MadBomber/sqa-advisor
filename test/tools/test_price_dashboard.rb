# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/bars"

class TestPriceDashboard < Minitest::Test
  Tool = SQA::Advisor::Tools::PriceDashboard

  def setup
    @chart_dir = Dir.mktmpdir("sqa-advisor-charts")
    @refreshed = []
    @tool      = tool
    store = SQA::Store.market
    store.save_stock(ticker: "dash", source: :yahoo_finance, name: "Dashboard Test Corp")
    store.save_prices("dash", Bars.daily(500))
    store.save_stock(ticker: "peer", source: :yahoo_finance, name: "Peer Corp")
    store.save_prices("peer", Bars.daily(500, close: ->(i) { 50 + (i * 0.1) }))
  end

  def teardown
    Tool.opener = nil
    %w[dash peer].each { SQA::Store.market.delete_stock(it) }
    FileUtils.remove_entry(@chart_dir)
  end

  # Records refreshes instead of fetching; "BAD" fails the way a refused download does.
  def tool
    chart_dir = @chart_dir
    refreshed = @refreshed
    Tool.new.tap do |t|
      t.define_singleton_method(:refresh_prices) do |symbol|
        refreshed << symbol
        raise SQA::DataFetchError, "refused" if symbol == "BAD"
      end
      t.define_singleton_method(:chart_dir) { |_env = ENV| chart_dir }
    end
  end

  def run_tool(**) = JSON.parse(@tool.execute(symbol: "dash", **))

  def test_execute_writes_the_page_and_returns_a_link_and_snapshot
    result = run_tool(range: "6mo", peers: "peer")

    assert_equal "DASH", result["symbol"]
    assert_match(/\A<!DOCTYPE html>/, File.read(result["dashboard"]))
    assert_equal "[DASH 6mo interactive dashboard](file://#{result['dashboard']})", result["markdown"]
    assert_equal "Dashboard Test Corp", result["name"]
    assert_equal "6M", result["window"]
    assert result["snapshot"].key?("RSI (14)")
    assert_equal %w[DASH PEER], result["peer_performance_pct"].keys.sort
  end

  def test_not_opened_without_an_opener
    refute run_tool["opened"]
  end

  def test_opener_receives_the_written_page
    opened = []
    Tool.opener = ->(path) { opened << path }
    result = run_tool

    assert result["opened"]
    assert_equal [result["dashboard"]], opened
  end

  def test_open_in_browser_switch
    assert_equal Tool::BROWSER, Tool.open_in_browser(true)
    assert_equal Tool::BROWSER, Tool.opener
    assert_nil Tool.open_in_browser(false)
    assert_nil Tool.opener
  end

  def test_refreshes_the_stock_peers_and_benchmark
    run_tool(peers: "peer")

    assert_equal %w[DASH PEER SPY], @refreshed
  end

  def test_a_peer_that_cannot_be_fetched_is_left_out
    result = run_tool(peers: "peer,bad")

    assert_equal %w[DASH PEER], result["peer_performance_pct"].keys.sort
  end

  def test_ranges_map_to_round_days
    assert_equal SQA::Chart::Dashboard::MIN_DAYS, @tool.dashboard_days("dash", "1mo")
    assert_equal 180, @tool.dashboard_days("dash", "6mo")
    assert_equal 365, @tool.dashboard_days("dash", "1y")
    assert_equal 1825, @tool.dashboard_days("dash", "5y")
    assert_equal 499, @tool.dashboard_days("dash", "max")
  end

  def test_errors_come_back_as_text
    assert_match(/Error building dashboard for ZZZZ: no price history/, @tool.execute(symbol: "zzzz"))
    assert_match(/unknown range/, @tool.execute(symbol: "dash", range: "7w"))
  end

  def test_page_is_saved_as_html_in_the_chart_dir
    path = run_tool["dashboard"]

    assert_equal File.expand_path(@chart_dir), File.dirname(path)
    assert_match(/dash-1y-\d{8}-\d{6}\.html\z/, path)
  end

  def test_round_days
    assert_equal 30, Tool.round_days(1)
    assert_equal 540, Tool.round_days(18)
    assert_equal 730, Tool.round_days(24)
  end

  def test_peer_list_parsing
    assert_equal %w[SPY QQQ], Tool.peer_list(" spy, qqq ,spy")
    assert_equal %w[AMD], Tool.peer_list(["amd"])
    assert_equal %w[SPY], Tool.peer_list(nil)
    assert_equal %w[SPY], Tool.peer_list("")
  end

  def test_file_url_escapes_spaces
    assert_equal "file:///tmp/my%20charts/a.html", Tool.file_url("/tmp/my charts/a.html")
  end

  def test_peer_performance
    rows = [{ t: 2, sym: "A", c: 12.0 }, { t: 1, sym: "A", c: 10.0 }, { t: 1, sym: "B", c: 20.0 }, { t: 2, sym: "B", c: 15.0 }]

    assert_equal({ "A" => 20.0, "B" => -25.0 }, Tool.peer_performance(rows))
  end

  def test_recent_patterns_newest_first
    hits = (1..7).map { |i| { t: i, date: "2026-01-0#{i}", name: "P#{i}", dir: i.even? ? 1 : -1 } }
    recent = Tool.recent_patterns(hits)

    assert_equal 5, recent.size
    assert_equal({ date: "2026-01-07", pattern: "P7", signal: "bearish" }, recent.first)
  end
end
