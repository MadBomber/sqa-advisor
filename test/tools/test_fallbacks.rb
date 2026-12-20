# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/bars"

# What the Yahoo-backed tools do when Yahoo fails: StockPrice answers from the
# market store, the fundamentals and news tools from their SourceChain (EDGAR,
# Alpaca, Alpha Vantage, FMP), and Yahoo itself is left alone after a 429.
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

    assert_match(/stored price history is unavailable \(no data for HL\) and the live quote failed: .*429/,
                 tool.execute(symbol: "HL"))
  end

  def test_stock_price_comes_from_the_store_with_live_fields_added
    tool = Bars.stub_history(Tools::StockPrice.new, Bars.daily(400))
    tool.define_singleton_method(:live_quote) { |symbol| { symbol: symbol, current_price: 99.0, market_cap: "1.2B" } }
    result = JSON.parse(tool.execute(symbol: "hl"))

    assert_equal "SQA market store (daily bars)", result["source"]
    assert_kind_of Numeric, result["last_close"]
    assert_equal "1.2B", result.dig("live", "market_cap")
    refute result.key?("live_quote_error")
  end

  def test_stock_price_falls_back_to_the_live_quote_without_stored_bars
    tool = Bars.stub_history(Tools::StockPrice.new, {})
    tool.define_singleton_method(:live_quote) { |symbol| { symbol: symbol, current_price: 11.7 } }
    result = JSON.parse(tool.execute(symbol: "HL"))

    assert_equal "Yahoo Finance (live)", result["source"]
    assert_match(/no data for HL/, result["stored_error"])
  end

  # --- The source chain ------------------------------------------------------

  def stub(tool, name, &)
    tool.define_singleton_method(name, &)
    tool
  end

  def refusing(tool, *names)
    names.each { |name| stub(tool, name) { |*| raise "no API key" } }
    tool
  end

  def edgar_financials
    SQA::FV::Financials.from_h(JSON.parse(File.read(File.join(__dir__, "..", "fixtures", "example_co.json"))))
  end

  # The tool, answering financials from the synthetic company fixture.
  def with_edgar(tool)
    fin = edgar_financials
    stub(tool, :financials) { |*| fin }
  end

  def test_chain_answers_from_the_first_source_and_names_the_ones_passed_over
    tool = Tools::IncomeStatement.new
    answer = tool.first_answer("x", "HL", [["A", -> { raise "HTTP 429" }], ["B", -> { { rows: [1] } }],
                                           ["C", -> { flunk "C must not be asked" }]])

    assert_equal({ "symbol" => "HL", "source" => "B", "rows" => [1], "sources_unavailable" => { "A" => "HTTP 429" } },
                 JSON.parse(answer))
  end

  def test_chain_error_names_every_source
    answer = Tools::IncomeStatement.new.first_answer("income statement", "HL",
                                                     [["A", -> { raise "one" }], ["B", -> { raise "two" }]])

    assert_equal "Error fetching income statement for HL: A: one; B: two", answer
    assert_equal "Error fetching income statement for HL: A: one; B: two", SQA::Advisor::FailureGuard.error_text(answer)
  end

  def test_statements_fall_back_to_edgar
    tool = with_edgar(failing_yahoo(Tools::IncomeStatement.new))
    result = JSON.parse(tool.execute(symbol: "exco"))

    assert_equal "SEC EDGAR", result["source"]
    assert_match(/429/, result.dig("sources_unavailable", "Yahoo Finance"))
    assert_operator result["income_statements"].size, :<=, 4
    assert result["income_statements"].first["total_revenue"]
  end

  def test_cash_flow_from_edgar_shows_outflows_negative
    tool = with_edgar(failing_yahoo(Tools::CashFlow.new))
    row  = JSON.parse(tool.execute(symbol: "EXCO"))["cash_flow_statements"].first

    assert row["capital_expenditures"].start_with?("-")
    refute_equal "N/A", row["free_cash_flow"]
  end

  def test_statements_fall_back_to_alpha_vantage_after_edgar
    tool = refusing(failing_yahoo(Tools::BalanceSheet.new), :financials)
    stub(tool, :av_annual_reports) do |function, _symbol, **|
      [{ "fiscalDateEnding" => "2025-12-31", "totalAssets" => 2.5e9, "totalLiabilities" => nil, "fn" => function }]
    end
    result = JSON.parse(tool.execute(symbol: "HL"))

    assert_equal "Alpha Vantage", result["source"]
    assert_equal({ "period" => "2025-12-31", "total_assets" => "2.50B" }, result["balance_sheets"].first.slice("period", "total_assets"))
    assert_equal ["Yahoo Finance", "SEC EDGAR"], result["sources_unavailable"].keys
  end

  def test_alpha_vantage_cash_flow_negates_outflows_and_adds_free_cash_flow
    values = Tools::CashFlow.new.av_values({ "operatingCashflow" => 5.0, "capitalExpenditures" => 2.0,
                                             "dividendPayout" => nil })

    assert_in_delta(-2.0, values["capitalExpenditures"])
    assert_in_delta 3.0, values["freeCashFlow"]
    assert_nil values["dividendPayout"]
  end

  def test_stock_info_from_alpha_vantage_overview
    tool = stub(failing_yahoo(Tools::StockInfo.new), :av_overview) do |*|
      { "Name" => "Hecla Mining", "Sector" => "BASIC MATERIALS", "MarketCapitalization" => 7.1e9, "Beta" => 1.4,
        "ProfitMargin" => 0.05 }
    end
    result = JSON.parse(tool.execute(symbol: "hl"))

    assert_equal "Alpha Vantage", result["source"]
    assert_equal "7.10B", result["market_cap"]
    assert_equal "5.0%", result["profit_margins"]
  end

  def test_stock_info_uses_fmp_profile_and_ratios
    tool = refusing(failing_yahoo(Tools::StockInfo.new), :av_overview)
    profile = { "companyName" => "Hecla Mining", "sector" => "Basic Materials", "beta" => 1.234567 }

    SQA::FMP.stub(:profile, profile) do
      SQA::FMP.stub(:ratios, { "priceToEarningsRatioTTM" => 41.2 }) do
        result = JSON.parse(tool.execute(symbol: "hl"))

        assert_equal "Hecla Mining", result["name"]
        assert_in_delta 1.2346, result["beta"]
        assert_in_delta 41.2, result["pe_ratio_ttm"]
        assert_equal "Financial Modeling Prep", result["source"]
      end
    end
  end

  def test_stock_info_falls_back_to_edgar_figures_last
    tool = refusing(failing_yahoo(Tools::StockInfo.new), :av_overview, :fmp_company)
    with_edgar(tool)
    result = JSON.parse(tool.execute(symbol: "EXCO"))

    assert_equal "SEC EDGAR", result["source"]
    assert result["profit_margins"].end_with?("%")
    assert result.key?("current_ratio")
  end

  def test_stock_info_reports_every_source_when_all_fail
    tool = refusing(failing_yahoo(Tools::StockInfo.new), :av_overview, :fmp_company, :financials)

    assert_match(/\AError fetching company info for HL: Yahoo Finance: HTTP 429.*Alpha Vantage: no API key/,
                 tool.execute(symbol: "HL"))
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

  def test_stock_dividends_from_alpha_vantage
    tool = stub(failing_yahoo(Tools::StockDividends.new), :av_overview) do |*|
      { "DividendPerShare" => 0.0375, "DividendYield" => 0.0032, "ExDividendDate" => "2026-11-20" }
    end
    result = JSON.parse(tool.execute(symbol: "HL"))

    assert result["pays_dividend"]
    assert_equal "0.32%", result["dividend_yield"]
  end

  def test_stock_dividends_reports_when_every_source_fails
    tool = refusing(failing_yahoo(Tools::StockDividends.new), :av_overview, :financials)

    SQA::FMP.stub(:dividends, ->(*) { raise "FMP HTTP 402" }) do
      assert_match(/429.*Financial Modeling Prep: FMP HTTP 402; SEC EDGAR: no API key/, tool.execute(symbol: "HL"))
    end
  end

  def test_stock_dividends_from_edgar_by_fiscal_year
    result = Tools::StockDividends.new.edgar_dividends(edgar_financials)

    assert_includes [true, false], result[:pays_dividend]
    assert result[:by_fiscal_year].first.key?(:fiscal_year)
  end

  def test_recommendations_from_alpha_vantage
    tool = stub(failing_yahoo(Tools::StockRecommendations.new), :av_overview) do |*|
      { "AnalystTargetPrice" => 12.5, "AnalystRatingBuy" => 3.0, "AnalystRatingHold" => 2.0 }
    end
    result = JSON.parse(tool.execute(symbol: "HL"))

    assert_in_delta 12.5, result["target_price_mean"]
    assert_equal 5, result["consensus_by_period"].first["total"]
    assert_raises(RuntimeError) { tool.av_recommendations({}) }
  end

  def test_news_falls_back_to_alpaca_headlines
    tool = Tools::StockNewsSentiment.new
    stub(tool, :search_news) { |*, **| raise LIMITED }
    stub(tool, :alpaca_headlines) { |_symbol, limit| ["Hecla beats estimates"].first(limit) }
    stub(tool, :classify_sentiment) { |_symbol, lines| lines.map { { "headline" => it, "sentiment" => "positive" } } }
    result = JSON.parse(tool.execute(symbol: "HL", count: 3))

    assert_equal "Alpaca (Benzinga news)", result["source"]
    assert_equal "Predominantly positive", result["overall_sentiment"]
  end

  def test_alpaca_news_needs_both_keys_and_reads_headlines
    assert_raises(RuntimeError) { Tools::AlpacaNews.headers({ "APCA_API_KEY_ID" => "id" }) }
    assert_equal %w[a b], Tools::AlpacaNews.headlines({ "news" => [{ "headline" => "a" }, { "headline" => "b" }] }, 2)
    assert_raises(RuntimeError) { Tools::AlpacaNews.headlines({ "news" => [] }, 2) }
  end

  # --- Alpha Vantage ----------------------------------------------------------

  def test_alpha_vantage_parses_numbers_and_missing_values
    av = Tools::AlphaVantageSource

    assert_equal({ "a" => 1.5, "b" => nil, "c" => "NYSE", "d" => nil },
                 av.numbers({ "a" => "1.5", "b" => "None", "c" => "NYSE", "d" => "-" }))
  end

  DAILY_LIMIT = "We have detected your API key as SECRETKEY123 and our standard API rate limit is 25 requests per day."

  def av_request(*answers, function: :overview)
    calls = answers.map { { "Information" => it } }
    Tools::AlphaVantageSource.request(-> { calls.shift || { "Symbol" => "HL" } }, function, ->(_) {})
  end

  def test_alpha_vantage_daily_limit_closes_the_source_with_the_key_redacted
    av    = Tools::AlphaVantageSource
    error = assert_raises(av::Refusal) { av_request(DAILY_LIMIT) }

    refute_match(/SECRETKEY123/, error.message)
    assert_match(/API key as \[redacted\]/, error.message)
    assert_match(/daily request limit reached/, assert_raises(RuntimeError) { av_request(function: :cash_flow) }.message)
  ensure
    av.reset!
  end

  def test_alpha_vantage_retries_once_when_asked_to_slow_down
    assert_equal({ "Symbol" => "HL" }, av_request("Please consider spreading out your free API requests (1 request per second)"))
  ensure
    Tools::AlphaVantageSource.reset!
  end

  def test_alpha_vantage_premium_endpoint_closes_only_that_function
    av = Tools::AlphaVantageSource
    assert_raises(av::Refusal) { av_request("This is a premium endpoint.") }

    assert_match(/not on this key's plan/, assert_raises(RuntimeError) { av_request }.message)
    assert_equal({ "Symbol" => "HL" }, av_request(function: :income_statement))
    assert_raises(RuntimeError) { av.check!({}) }
  ensure
    av.reset!
  end

  def test_alpha_vantage_without_a_key_refuses_before_any_request
    assert_raises(RuntimeError) { Tools::AlphaVantageSource.key({}) }
    assert_equal "k", Tools::AlphaVantageSource.key({ "ALPHAVANTAGE_API_KEY" => "k" })
  end

  # --- FailureGuard sources ---------------------------------------------------

  def test_tools_with_a_fallback_are_not_closed_with_yahoo
    source = SQA::Advisor::GuardedTool.method(:source_for)

    assert_equal "Stock Price", source.call(Tools::StockPrice)
    assert_equal "Stock Info", source.call(Tools::StockInfo)
    assert_equal "Balance Sheet", source.call(Tools::BalanceSheet)
    assert_equal "Stock News Sentiment", source.call(Tools::StockNewsSentiment)
  end
end
