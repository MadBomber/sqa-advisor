# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/bars"

# What the Yahoo-backed tools do when Yahoo fails: StockPrice answers from the
# market store, StockInfo and StockDividends from FMP, and Yahoo itself is left
# alone for a cooldown after a 429.
class TestFallbacks < Minitest::Test
  Tools  = SQA::Advisor::Tools
  YAHOO  = Tools::YahooFinance
  LIMITED = RuntimeError.new("HTTP 429 Too Many Requests from Yahoo Finance")

  def teardown
    YAHOO.blocked_until = nil
  end

  def failing_yahoo(tool)
    tool.define_singleton_method(:quote_summary) { |*| raise LIMITED }
    tool
  end

  def with_fmp_key(value = "test-key", &)
    original = ENV.fetch("FMP_API_KEY", nil)
    ENV["FMP_API_KEY"] = value
    yield
  ensure
    original ? ENV["FMP_API_KEY"] = original : ENV.delete("FMP_API_KEY")
  end

  # --- Yahoo cooldown --------------------------------------------------------

  def test_yahoo_fails_fast_during_a_rate_limit_cooldown
    now = Time.now
    YAHOO.rate_limited!(now)

    error = assert_raises(RuntimeError) { YAHOO.check_rate_limit!(now + 10) }
    assert_match(/Too Many Requests.*110s/, error.message)
    assert_nil YAHOO.check_rate_limit!(now + YAHOO::RATE_LIMIT_COOLDOWN + 1)
  end

  # --- StockPrice -> market store -------------------------------------------

  def test_stock_price_answers_from_stored_bars_when_yahoo_fails
    tool   = Bars.stub_history(failing_yahoo(Tools::StockPrice.new), Bars.daily(400))
    result = JSON.parse(tool.execute(symbol: "hl"))

    assert_equal "SQA market store (daily bars)", result["source"]
    assert_match(/429/, result["live_quote_error"])
    assert_kind_of Numeric, result["week_52_high"]
    assert result["history_covers_full_year"]
  end

  def test_stock_price_reports_both_failures
    tool = Bars.stub_history(failing_yahoo(Tools::StockPrice.new), {})

    assert_match(/429.*stored price history is also unavailable: no data for HL/, tool.execute(symbol: "HL"))
  end

  # --- StockInfo / StockDividends -> FMP -------------------------------------

  def test_stock_info_uses_fmp_profile_and_ratios
    tool = failing_yahoo(Tools::StockInfo.new)
    profile = { "companyName" => "Hecla Mining", "sector" => "Basic Materials", "beta" => 1.234567 }

    SQA::FMP.stub(:profile, profile) do
      SQA::FMP.stub(:ratios, { "priceToEarningsRatioTTM" => 41.2 }) do
        result = with_fmp_key { JSON.parse(tool.execute(symbol: "hl")) }

        assert_equal "Hecla Mining", result["name"]
        assert_in_delta 1.2346, result["beta"]
        assert_in_delta 41.2, result["pe_ratio_ttm"]
        assert_match(/Financial Modeling Prep/, result["source"])
      end
    end
  end

  def test_stock_info_without_an_fmp_key_reports_the_yahoo_error
    tool = failing_yahoo(Tools::StockInfo.new)

    assert_match(/\AError fetching company info for HL: HTTP 429/, with_fmp_key("") { tool.execute(symbol: "HL") })
  end

  def test_stock_dividends_summarizes_fmp_payments
    payments = [{ "date" => "2025-03-01", "dividend" => 0.1 }, { "date" => "2026-03-01", "dividend" => 0.2 },
                { "date" => "2026-09-01", "dividend" => 0.3, "frequency" => "Semi-Annual" }]
    summary = Tools::StockDividends.new.dividend_summary(payments, Date.new(2026, 12, 1))

    assert summary[:pays_dividend]
    assert_in_delta 0.5, summary[:dividends_last_12_months]
    assert_equal 2, summary[:payments_last_12_months]
    assert_equal "2026-09-01", summary[:last_ex_dividend_date]
  end

  def test_stock_dividends_reports_when_fmp_fails_too
    tool = failing_yahoo(Tools::StockDividends.new)

    SQA::FMP.stub(:dividends, ->(*) { raise "FMP HTTP 402" }) do
      assert_match(/429.*FMP fallback also failed: FMP HTTP 402/, with_fmp_key { tool.execute(symbol: "HL") })
    end
  end

  # --- FailureGuard sources ---------------------------------------------------

  def test_tools_with_a_fallback_are_not_closed_with_yahoo
    source = SQA::Advisor::GuardedTool.method(:source_for)

    assert_equal "Stock Price", source.call(Tools::StockPrice)
    assert_equal("Stock Info", with_fmp_key { source.call(Tools::StockInfo) })
    assert_equal "Yahoo Finance", with_fmp_key("") { source.call(Tools::StockInfo) }
    assert_equal "Yahoo Finance", source.call(Tools::BalanceSheet)
  end
end
