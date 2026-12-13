# frozen_string_literal: true

require "test_helper"
require "stringio"

class TestPreloader < Minitest::Test
  Preloader = SQA::Advisor::Preloader

  # Refreshes by writing rows to a throwaway store, or raises for listed symbols.
  class FakePreloader < Preloader
    attr_reader :market_store, :pauses

    def initialize(store, failing: [])
      super(pause: 0.5, sleeper: self)
      @market_store = store
      @failing      = failing
      @pauses       = []
    end

    def sleep(seconds) = @pauses << seconds

    def refresh_prices(symbol)
      raise SQA::DataFetchError, "every source failed -- fmp: HTTP 402" if @failing.include?(symbol)

      @market_store.save_stock(ticker: symbol, source: :fmp)
      @market_store.save_prices(symbol, [{ "timestamp" => "2026-12-07", "open_price" => 1.0, "high_price" => 2.0,
                                           "low_price" => 0.5, "close_price" => 1.5, "adj_close_price" => 1.5,
                                           "volume" => 10 }])
    end
  end

  # Refetches by writing `bars` rows from `source` into the scratch store.
  class RefetchPreloader < Preloader
    attr_reader :market_store

    def initialize(store, bars:, source:)
      super(pause: 0, mode: :refetch)
      @market_store = store
      @bars         = bars
      @source       = source
    end

    def fetch_into(store, symbol)
      raise SQA::DataFetchError, "every source failed" if @bars.zero?

      store.save_stock(ticker: symbol, source: @source)
      store.save_prices(symbol, TestPreloader.rows(@bars))
    end
  end

  def self.rows(count, start: Date.new(2026, 1, 2))
    Array.new(count) do |i|
      { "timestamp" => (start + i).iso8601, "open_price" => 1.0, "high_price" => 2.0, "low_price" => 0.5,
        "close_price" => 1.5, "adj_close_price" => 1.5, "volume" => 10 }
    end
  end

  def seed_alpha_vantage(bars)
    @store.save_stock(ticker: "PAAS", source: :alpha_vantage)
    @store.save_prices("PAAS", TestPreloader.rows(bars, start: Date.new(2026, 7, 20)))
  end

  # Stands in for File: one fake file, everything else is a plain word.
  FakeFile = Struct.new(:path, :text) do
    def file?(name) = name == path
    def read(_name) = text
  end

  def setup
    @dir   = Dir.mktmpdir("sqa-advisor-preload")
    @store = SQA::Store::Market.new(File.join(@dir, "sqa.db"))
  end

  def teardown
    @store.close
    FileUtils.remove_entry(@dir)
  end

  def test_symbols_come_from_words_comma_lists_and_files
    file = FakeFile.new("silver.txt", "AG  # First Majestic\nhl\n\nslv,paas\n")

    assert_equal %w[PAAS HL AG SLV], Preloader.symbols(["paas,hl", "silver.txt"], file: file)
  end

  def test_run_reports_each_symbol_and_pauses_between_them
    preloader = FakePreloader.new(@store, failing: ["HL"])
    seen      = []
    results   = preloader.run(%w[PAAS HL]) { seen << it.symbol }

    assert_equal %w[PAAS HL], seen
    assert_equal [0.5], preloader.pauses
    assert_equal [1, "2026-12-07", "fmp"], results.first.to_h.values_at(:bars, :last_date, :source)
    refute results.last.ok?
    assert_match(/every source failed/, results.last.error)
  end

  def test_cli_preload_prints_a_line_per_symbol_and_fails_when_any_symbol_failed
    out    = StringIO.new
    cli    = SQA::Advisor::CLI.new(["--no-color"], out: out, err: StringIO.new, env: {})
    status = cli.preload(%w[PAAS HL], preloader: FakePreloader.new(@store, failing: ["HL"]))

    assert_equal 1, status
    assert_match(/✓ PAAS   1 bars through 2026-12-07 \(fmp\)/, out.string)
    assert_match(/✗ HL     every source failed/, out.string)
  end

  def test_refetch_replaces_a_shorter_history
    seed_alpha_vantage(3)
    result = RefetchPreloader.new(@store, bars: 5, source: :yahoo_finance).load("PAAS")

    assert_equal [5, "yahoo_finance", "2026-01-06"], [result.bars, result.source, result.last_date]
    assert_match(/replaced 3 stored bars/, result.line)
  end

  def test_refetch_keeps_the_stored_history_when_the_new_one_is_not_longer
    seed_alpha_vantage(3)
    result = RefetchPreloader.new(@store, bars: 3, source: :alpha_vantage).load("PAAS")

    assert_equal [3, "alpha_vantage", "2026-07-22"], [result.bars, result.source, result.last_date]
    assert_match(/kept: refetch got 3 bars from alpha_vantage, not more than 3/, result.line)
  end

  def test_a_failed_refetch_leaves_the_stored_rows_alone
    seed_alpha_vantage(3)
    result = RefetchPreloader.new(@store, bars: 0, source: :fmp).load("PAAS")

    refute result.ok?
    assert_equal 3, @store.price_count("PAAS")
    assert_equal "alpha_vantage", @store.stock("PAAS")["source"]
  end

  def test_cli_passes_refetch_to_the_preloader
    assert_equal :refetch, cli_options(["--preload", "--refetch", "PAAS"])[:preload_mode]
    assert_equal :update, cli_options(["--preload", "PAAS"])[:preload_mode]
  end

  def cli_options(argv) = SQA::Advisor::CLI.new(argv, out: StringIO.new, err: StringIO.new, env: {}).options

  def test_cli_preload_without_symbols_is_a_usage_error
    err = StringIO.new
    cli = SQA::Advisor::CLI.new(["--preload"], out: StringIO.new, err: err, env: {})

    assert_equal 2, cli.run
    assert_match(/needs symbols/, err.string)
  end
end
