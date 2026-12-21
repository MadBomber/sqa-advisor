# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/bars"

# The scout's tools: ScreenCatalog, RunScreen, Peers, Correlation, Holdings
# and StoreTickers, over a throwaway market store and screens file.
class TestScoutTools < Minitest::Test
  Tools = SQA::Advisor::Tools

  SCREENS = <<~YAML
    rising:
      description: Closing above its 20-day SMA
      where: close > sma_20
    movers:
      description: Biggest one-day moves
      order: roc_1 DESC
      limit: 5
  YAML

  def setup
    @dir   = Dir.mktmpdir("sqa-scout")
    @store = SQA::Store::Market.new(File.join(@dir, "sqa.db"))
    @path  = File.join(@dir, "screens.yml")
    File.write(@path, SCREENS)
    seed("up") { |i| 100.0 + i + (i.even? ? 0.5 : 0) }
    seed("twin") { |i| 2 * (100.0 + i + (i.even? ? 0.5 : 0)) }
    seed("down") { |i| 300.0 - i - (i.even? ? 0.5 : 0) }
    Tools::StoreTickers.reset
  end

  def teardown
    @store.close
    FileUtils.remove_entry(@dir)
  end

  def seed(ticker, &close)
    @store.save_stock(ticker:, source: :test)
    @store.save_prices(ticker, Bars.daily(60, close:))
  end

  # The tool reading the throwaway store (and screens file, when it has one).
  def tool(klass)
    store = @store
    path  = @path
    klass.new.tap do |instance|
      instance.define_singleton_method(:market_store) { store }
      instance.define_singleton_method(:screens_path) { path } if instance.respond_to?(:screens_path)
    end
  end

  def reply(klass, **) = JSON.parse(tool(klass).execute(**))

  # --- helpers

  def test_ticker_lists_take_commas_spaces_and_any_case_once_each
    assert_equal %w[nvda amd tsm], Tools::ScoutHelpers.ticker_list("NVDA, amd  tsm,nvda")
    assert_equal({}, Tools::ScoutHelpers.tickers_option(" "))
    assert_equal({ tickers: %w[up] }, Tools::ScoutHelpers.tickers_option("UP"))
  end

  def test_tidy_upcases_the_ticker_and_rounds
    assert_equal({ "ticker" => "UP", "close" => 1.2346 }, Tools::ScoutHelpers.tidy("ticker" => "up", "close" => 1.234567))
  end

  # --- ScreenCatalog

  def test_the_catalog_lists_the_saved_screens
    screens = reply(Tools::ScreenCatalog)["screens"]

    assert_equal(%w[rising movers], screens.map { it["name"] })
    assert_equal "close > sma_20", screens.first["where"]
    refute screens.last.key?("where")
  end

  def test_a_fingerprint_names_the_screens_a_stock_matches_but_not_ranking_ones
    result = reply(Tools::ScreenCatalog, symbol: "UP")

    assert_equal "UP", result["symbol"]
    assert_equal %w[rising], result["matches"]
    assert_equal @store.last_price_date("up"), result["as_of"]
    assert_empty reply(Tools::ScreenCatalog, symbol: "down")["matches"]
  end

  def test_a_fingerprint_of_an_unstored_stock_says_so
    assert_match(/no stored daily bars for NOPE/, tool(Tools::ScreenCatalog).execute(symbol: "nope"))
  end

  # --- RunScreen

  def test_a_saved_screen_runs_across_the_store
    result = reply(Tools::RunScreen, name: "rising")

    assert_equal "rising", result["screen"]
    assert_equal %w[TWIN UP], result["rows"].map { it["ticker"] }.sort
    assert_equal 2, result["returned"]
    assert result["rows"].first.key?("sma_20")
  end

  def test_a_custom_condition_over_named_tickers
    result = reply(Tools::RunScreen, where: "close < sma_20", tickers: "down, up")

    assert_equal "custom", result["screen"]
    assert_equal(%w[DOWN], result["rows"].map { it["ticker"] })
  end

  def test_an_order_alone_ranks_and_the_limit_is_capped
    result = reply(Tools::RunScreen, order: "close DESC", limit: 500)

    assert_equal(%w[TWIN DOWN UP], result["rows"].map { it["ticker"] })
    assert_equal "close DESC", result["order"]
  end

  def test_a_limit_cuts_the_rows
    assert_equal 1, reply(Tools::RunScreen, name: "rising", limit: 1)["rows"].size
  end

  def test_nothing_to_screen_on_is_an_error
    assert_match(/give a saved screen's name, or a where condition or order/, tool(Tools::RunScreen).execute)
  end

  def test_an_unknown_screen_points_at_the_catalog
    assert_equal "Error: there is no saved screen named nope; ScreenCatalog lists them.",
                 tool(Tools::RunScreen).execute(name: "nope")
  end

  def test_a_bad_condition_is_reported
    assert_match(/\AError running the screen:/, tool(Tools::RunScreen).execute(where: "close >>> 1"))
  end

  # --- Peers

  def test_peers_are_marked_with_whether_the_store_has_them
    quote = SQA::Finviz::Quote.new(
      ticker: "UP", company: "Up Corp", categories: { sector: "Technology", industry: "Semiconductors",
                                                       country: "USA" },
      snapshot: {}, description: "", peers: %w[TWIN AMD], held_by: %w[SMH], ratings: [], news: [],
      insider_trades: [], fetched_at: Time.now
    )
    peers = tool(Tools::Peers)
    peers.define_singleton_method(:finviz_quote) { |_symbol| quote }
    result = JSON.parse(peers.execute(symbol: "up"))

    assert_equal "Semiconductors", result["industry"]
    assert_equal [{ "ticker" => "TWIN", "in_store" => true }, { "ticker" => "AMD", "in_store" => false }],
                 result["peers"]
    assert_equal [{ "ticker" => "SMH", "in_store" => false }], result["held_by_etfs"]
  end

  def test_peers_report_a_failed_lookup
    assert_match(/\AError fetching peers for UP: Finviz is not reachable/, tool(Tools::Peers).execute(symbol: "up"))
  end

  # --- Correlation

  def test_correlation_lists_both_ends_of_the_store
    result = reply(Tools::Correlation, symbol: "UP", days: 40, count: 1)

    assert_equal 2, result["compared"]
    assert_equal "DOWN", result["least_correlated"].first["ticker"]
    assert_equal "TWIN", result["most_correlated"].first["ticker"]
    assert_operator result["most_correlated"].first["correlation"], :>, 0.99
  end

  def test_correlation_with_named_tickers_lists_each
    result = reply(Tools::Correlation, symbol: "up", tickers: "twin", days: 40)

    assert_equal(%w[TWIN], result["correlations"].map { it["ticker"] })
    refute result.key?("least_correlated")
  end

  def test_correlation_ends_default_and_clamp
    assert_equal Tools::Correlation::COUNT, Tools::Correlation.ends(nil)
    assert_equal Tools::Correlation::MAX_COUNT, Tools::Correlation.ends(99)
  end

  # --- Holdings

  def test_holdings_list_each_portfolio_and_its_positions
    portfolio = SQA::Store::Portfolio.new(File.join(@dir, "portfolio.db"))
    id        = portfolio.create_portfolio(name: "Roth", kind: "real", initial_cash: 10_000.0)
    portfolio.record_trade(portfolio_id: id, ticker: "up", action: "buy", shares: 10, price: 150.0)
    holdings = Tools::Holdings.new
    holdings.define_singleton_method(:portfolio_store) { portfolio }
    result = JSON.parse(holdings.execute)

    assert_equal [{ "name" => "Roth", "kind" => "real",
                    "positions" => [{ "ticker" => "UP", "shares" => 10.0, "average_cost" => 150.0 }] }],
                 result["portfolios"]
  ensure
    portfolio&.close
  end

  # --- StoreTickers

  # The tool with downloads that store bars for the scripted tickers and fail for the rest.
  def downloader(fetched)
    store = @store
    tool(Tools::StoreTickers).tap do |instance|
      instance.define_singleton_method(:refresh_prices) do |ticker|
        raise SQA::DataFetchError, "no source has #{ticker}" unless fetched.include?(ticker)

        store.save_stock(ticker:, source: :test)
        store.save_prices(ticker, Bars.daily(30))
      end
    end
  end

  def test_store_tickers_adds_new_ones_and_reports_stored_ones
    result = JSON.parse(downloader(%w[amd]).execute(symbols: "UP, AMD"))

    assert_equal(['in store', 'added'], result["tickers"].map { it["status"] })
    assert_equal 30, result["tickers"].last["bars"]
    assert_equal 4, result["new_allowed_left"]
  end

  def test_store_tickers_reports_a_failed_download
    status = JSON.parse(downloader([]).execute(symbols: "nope"))["tickers"].first

    assert_equal "failed", status["status"]
    assert_match(/no source has nope/, status["error"])
  end

  def test_store_tickers_refuses_more_than_the_limit_per_request
    tickers = %w[a1 a2 a3 a4 a5 a6]
    result  = JSON.parse(downloader(tickers).execute(symbols: tickers.join(",")))["tickers"]

    assert_equal(["added"] * 5, result.first(5).map { it["status"] })
    assert_match(/\Arefused: 5 new tickers/, result.last["status"])
    Tools::StoreTickers.reset

    assert_equal "added", JSON.parse(downloader(%w[a6]).execute(symbols: "a6"))["tickers"].first["status"]
  end

  def test_store_tickers_needs_symbols
    assert_equal "Error: give one or more ticker symbols.", tool(Tools::StoreTickers).execute(symbols: " ")
  end
end
