# frozen_string_literal: true

require_relative "../test_helper"

class TestPriceHistory < Minitest::Test
  # A bare host for the mixin, pointed at a throwaway store and never refreshing.
  class Host
    include SQA::Advisor::Tools::PriceHistory

    attr_reader :market_store, :refreshed

    def initialize(store)
      @market_store = store
      @refreshed    = []
    end

    def refresh_prices(symbol) = @refreshed << symbol
  end

  TODAY = Date.new(2026, 6, 30)

  def setup
    @dir   = Dir.mktmpdir("sqa-advisor-prices")
    @store = SQA::Store::Market.new(File.join(@dir, "sqa.db"))
    @host  = Host.new(@store)
  end

  def teardown
    @store.close
    FileUtils.remove_entry(@dir)
  end

  def row(date, close, **overrides)
    { "timestamp" => date, "open_price" => close - 1, "high_price" => close + 1, "low_price" => close - 2,
      "close_price" => close, "adj_close_price" => close / 2.0, "volume" => 1_000 }.merge(overrides)
  end

  def seed(ticker, source, rows)
    @store.save_stock(ticker: ticker, source: source)
    @store.save_prices(ticker, rows)
  end

  def test_range_start_maps_labels_to_dates
    assert_equal Date.new(2026, 5, 30), @host.range_start("1mo", TODAY)
    assert_equal Date.new(2016, 6, 30), @host.range_start(" 10Y ", TODAY)
    assert_nil @host.range_start("max", TODAY)
    assert_match(/unknown range 'ytd'/, assert_raises(ArgumentError) { @host.range_start("ytd", TODAY) }.message)
  end

  def test_price_source_keeps_the_stored_source_and_defaults_for_new_tickers
    seed("aapl", :yahoo_finance, [row("2026-06-29", 100.0)])

    assert_equal :yahoo_finance, @host.price_source("AAPL")
    assert_equal @host.new_ticker_source, @host.price_source("NOPE")
  end

  def test_a_stored_ticker_without_rows_is_new
    @store.save_stock(ticker: "paas", source: :yahoo_finance)

    assert_equal @host.new_ticker_source, @host.price_source("PAAS")
  end

  def test_new_tickers_prefer_fmp_when_a_key_is_set
    assert_equal :fmp, @host.new_ticker_source({ "FMP_API_KEY" => "k" })
    assert_equal :yahoo_finance, @host.new_ticker_source({ "FMP_API_KEY" => "" })
    assert_equal :yahoo_finance, @host.new_ticker_source({})
  end

  def test_within_range_counts_back_from_the_last_row
    rows = [row("2025-01-02", 1.0), row("2026-03-02", 2.0), row("2026-06-01", 3.0)]

    assert_equal(%w[2026-03-02 2026-06-01], @host.within_range(rows, "6mo").map { it["timestamp"] })
    assert_equal rows, @host.within_range(rows, "max")
    assert_equal [], @host.within_range([], "1y")
  end

  def test_at_least_a_year_widens_short_ranges_only
    assert_equal "1y", @host.at_least_a_year("3mo")
    assert_equal "2y", @host.at_least_a_year("2y")
    assert_equal "max", @host.at_least_a_year("max")
  end

  def test_complete_rows_drops_rows_missing_a_price
    rows = [row("2026-06-26", 100.0), row("2026-06-29", 101.0, "open_price" => nil)]

    assert_equal(["2026-06-26"], @host.complete_rows(rows).map { |r| r["timestamp"] })
  end

  def test_adjusted_close_falls_back_to_the_close
    assert_in_delta 50.0, @host.adjusted_close(row("2026-06-29", 100.0))
    assert_in_delta 100.0, @host.adjusted_close(row("2026-06-29", 100.0, "adj_close_price" => nil))
  end

  def test_price_history_refreshes_then_reads_the_store_within_the_range
    seed("aapl", :yahoo_finance, [row("2026-01-02", 90.0), row("2026-06-26", 100.0), row("2026-06-29", 101.0)])

    rows = @host.price_history("AAPL", range: "1mo", today: TODAY)

    assert_equal ["AAPL"], @host.refreshed
    assert_equal(%w[2026-06-26 2026-06-29], rows.map { |r| r["timestamp"] })
    assert_equal 3, @host.price_history("AAPL", range: "max", today: TODAY).size
  end

  def test_price_history_rejects_a_bad_range_before_touching_the_store
    assert_raises(ArgumentError) { @host.price_history("AAPL", range: "forever", today: TODAY) }
    assert_empty @host.refreshed
  end

  def test_refresh_prices_loads_through_sqa_stock_against_the_given_store
    seed("aapl", :yahoo_finance, [row(Date.today.iso8601, 100.0)]) # current, so no network update
    tool = SQA::Advisor::Tools::StrategyLab.new
    store = @store
    tool.define_singleton_method(:market_store) { store }

    stock = tool.refresh_prices("AAPL")

    assert_kind_of SQA::Stock, stock
    assert_same @store, stock.store
    assert_equal 1, stock.df.size
  end

  def test_default_market_store_is_the_configured_sqa_db
    assert_same SQA::Store.market, SQA::Advisor::Tools::StrategyLab.new.market_store
    assert SQA::Store.market_path.to_s.start_with?(SQA_ADVISOR_TEST_DATA_DIR)
  end
end
