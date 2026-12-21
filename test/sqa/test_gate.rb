# frozen_string_literal: true

require "test_helper"
require_relative "../support/bars"

# Team::Gate: whether the scout steps in on an investment opinion.
class TestGate < Minitest::Test
  Gate = SQA::Advisor::Team::Gate

  SCREENS = <<~YAML
    overbought:
      description: Rising fast
      where: close > sma_20
    oversold:
      description: Not a warning screen
      where: close > sma_20
  YAML

  # Stands in for the WallStreetZen tool: one overview page, or an error.
  class FakeZen
    def initialize(page) = @page = page

    def zen_page(_ticker, _name) = @page.is_a?(Exception) ? raise(@page) : @page
  end

  def setup
    @dir   = Dir.mktmpdir("sqa-gate")
    @store = SQA::Store::Market.new(File.join(@dir, "sqa.db"))
    File.write(File.join(@dir, "screens.yml"), SCREENS)
    @store.save_stock(ticker: "up", source: :test)
    @store.save_prices("up", Bars.daily(60, close: ->(i) { 100.0 + i }))
  end

  def teardown
    @store.close
    FileUtils.remove_entry(@dir)
  end

  def catalog
    store = @store
    path  = File.join(@dir, "screens.yml")
    SQA::Advisor::Tools::ScreenCatalog.new.tap do |tool|
      tool.define_singleton_method(:market_store) { store }
      tool.define_singleton_method(:screens_path) { path }
    end
  end

  def overview(grade: "C", price: 100.0, fair: 100.0)
    { insight: { zen_rating_grade: grade, price: price, fair_value: fair } }
  end

  def gate(page = overview) = Gate.new(catalog:, zen: FakeZen.new(page))

  def test_a_bearish_screen_match_is_a_warning_but_other_screens_are_not
    assert_equal ["UP matches the overbought screen"], gate.reasons(%w[UP])
  end

  def test_a_weak_zen_rating_and_a_rich_price_are_warnings
    reasons = gate(overview(grade: "F", price: 150.0, fair: 100.0)).reasons(%w[up])

    assert_includes reasons, "UP has a Zen Rating of strong_sell"
    assert_includes reasons, "UP trades 50% above WallStreetZen's fair value"
  end

  def test_a_healthy_stock_shows_no_warning
    assert_empty gate(overview(grade: "A", price: 100.0, fair: 120.0)).reasons(%w[flat])
  end

  def test_sources_that_cannot_be_read_give_no_sign
    assert_empty gate(RuntimeError.new("WallStreetZen is down")).reasons(%w[nope])
  end

  def test_zen_reasons_thresholds
    assert_empty Gate.zen_reasons("X", { zen_rating: { zen_rating: "hold" }, valuation: { fair_value_upside: -0.19 } })
    assert_equal ["X has a Zen Rating of sell", "X trades 25% above WallStreetZen's fair value"],
                 Gate.zen_reasons("X", { zen_rating: { zen_rating: "sell" }, valuation: { fair_value_upside: -0.2 } })
    assert_empty Gate.zen_reasons("X", {})
  end

  def test_at_most_three_symbols_are_checked
    checked = []
    probe   = gate
    probe.define_singleton_method(:technical) { |symbol| (checked << symbol) && [] }
    probe.define_singleton_method(:valuation) { |_symbol| [] }
    probe.reasons(%w[a b c d])

    assert_equal %w[a b c], checked
  end
end
