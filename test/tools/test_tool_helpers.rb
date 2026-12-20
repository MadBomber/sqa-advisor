# frozen_string_literal: true

require_relative "../test_helper"

# The small helpers the tools' #execute methods are built from, each without the network.
class TestToolHelpers < Minitest::Test
  Tools = SQA::Advisor::Tools
  Response = Struct.new(:code, :body) do
    def success? = (200..299).cover?(code)
  end

  class Reader
    include SQA::Advisor::Tools::YahooFinance
  end

  def test_json_reply
    assert_equal({ "a" => 1 }, Tools::JsonReply.new(Response.new(200, '{"a":1}')).parse!)
    error = assert_raises(RuntimeError) { Tools::JsonReply.new(Response.new(500, "")).parse!(" from X") }
    assert_equal "HTTP 500 from X", error.message
    assert_equal [], Tools::JsonReply.new(Response.new(404, "")).data_or([])
  end

  def test_calculator_steps
    calc = Tools::Calculator.new
    assert_equal "1000**2", calc.normalize(" 1,000^2 ")
    refute calc.allowed?("system('ls')")
    assert_equal "Math.sqrt(4) * Math::E", calc.to_ruby("sqrt(4) * e")
    assert_equal "3", calc.format_result(3.0)
    assert_equal "0.5", calc.format_result(0.5)
  end

  def test_currency_request_and_conversion
    request = Tools::CurrencyConverter::Request.parse(amount: "100", base: " usd", quote: "eur ")
    assert_equal({ from: "USD", to: "EUR", amount: 100.0 }, request.query)
    out = request.convert({ "rates" => { "EUR" => 92.0 }, "date" => "2026-01-02" })
    assert_equal "100.0 USD = 92.0 EUR", out[:formatted]
    assert_in_delta 0.92, out[:exchange_rate]
    assert_raises(RuntimeError) { request.convert({ "rates" => {} }) }
    assert_raises(RuntimeError) { Tools::CurrencyConverter::Request.parse(amount: 0, base: "USD", quote: "EUR") }
    assert_raises(RuntimeError) { Tools::CurrencyConverter.new.rates_data({ "message" => "bad" }) }
  end

  def test_date_tool_clock
    clock = Tools::DateTool::Clock.new(now: Time.utc(2026, 3, 31, 10, 5, 6))
    assert_equal Time.utc(2026, 2, 28, 10, 5, 6), clock.ago(1, "month")
    assert_equal Time.utc(2024, 12, 31, 10, 5, 6), clock.months_ago(15)
    assert_equal Time.utc(2026, 3, 17, 10, 5, 6), clock.ago(2, "week")
    assert_equal Time.utc(2024, 3, 31, 10, 5, 6), clock.years_ago(2)
    tool = Tools::DateTool.new
    assert_equal clock.yesterday, tool.resolve_time("yesterday", clock)
    assert_equal clock.days_ago(3), tool.resolve_time("3 days ago", clock)
    assert_equal "%Y", tool.strftime_format("%Y")
    assert_equal Tools::DateTool::DEFAULT_FORMAT, tool.strftime_format(nil)
  end

  def test_news_sentiment_helpers
    tool = Tools::StockNewsSentiment.new
    assert_equal 8, tool.headline_limit(nil)
    assert_equal 15, tool.headline_limit("99")
    assert_equal %w[A], tool.headlines([{ "title" => "A" }, {}, { "title" => "B" }], 1)
    assert_equal tool.all_neutral(%w[A]), tool.parse_classification("no json", %w[A])
    assert_equal [{ "headline" => "A", "sentiment" => "positive" }],
                 tool.parse_classification('x [{"headline":"A","sentiment":"positive"}] y', %w[A])
    assert_includes tool.sentiment_prompt("AAPL", %w[A B]), "2. B"
    assert_equal "Slightly positive", tool.sentiment_summary([{ "sentiment" => "positive" }, { "sentiment" => "neutral" }])
    assert_equal "Mixed / neutral", tool.sentiment_label(0, 0, 0)
    assert_equal "Predominantly negative", tool.sentiment_label(0, 2, 1)
  end

  def test_yahoo_helpers
    reader = Reader.new
    assert_equal "2.50B", reader.format_large_number(2.5e9)
    assert_equal "-1.20T", reader.format_large_number(-1.2e12)
    assert_equal "999.5", reader.format_large_number(999.5)
    assert_equal "N/A", reader.format_large_number(nil)
    assert Tools::YahooFinance.bad_crumb?("")
    refute Tools::YahooFinance.bad_crumb?("abc123")
    jar = ["# Netscape\n", "\n", "#HttpOnly_.yahoo.com\tTRUE\t/\tTRUE\t0\tX\t1\n",
           ".yahoo.com\tTRUE\t/\tTRUE\t0\tA\t1\n", ".yahoo.com\tTRUE\t/\tTRUE\t0\tB\t2\n"]
    assert_equal "A=1; B=2", Tools::YahooFinance.cookie_header(jar)
    assert_raises(RuntimeError) { Tools::YahooFinance.cookie_header([]) }
    assert_equal({ "x" => 1 }, reader.summary_result({ "quoteSummary" => { "result" => [{ "x" => 1 }] } }, "A"))
    assert_raises(RuntimeError) { reader.summary_result({ "quoteSummary" => { "result" => [] } }, "A") }
  end

  def test_yahoo_too_many_starts_cooldown
    assert_nil Tools::YahooFinance.check_too_many!(Response.new(200, ""))
    assert_raises(RuntimeError) { Tools::YahooFinance.check_too_many!(Response.new(429, "")) }
    assert Tools::YahooFinance.blocked_until
  ensure
    Tools::YahooFinance.blocked_until = nil
  end

  def test_statement_and_quote_tools_shape_data
    statement = { "endDate" => 1_767_225_600, "totalCashFromOperatingActivities" => 5e9, "capitalExpenditures" => -1e9 }
    row = Tools::CashFlow.new.cash_flow_row(statement)
    assert_equal "4.00B", row[:free_cash_flow]
    assert_equal "2026-01-01", row[:period]
    assert_nil Tools::CashFlow.new.free_cash_flow({})

    info = Tools::StockDividends.new.dividend_info({ "summaryDetail" => {} })
    assert_equal Tools::StockDividends::NO_DIVIDEND, info[:note]

    recs = Tools::StockRecommendations.new.recommendations({ "financialData" => { "targetMeanPrice" => 9.5 } })
    assert_equal({ target_price_mean: 9.5, consensus_by_period: [], recent_analyst_actions: [] }, recs)
    assert_raises(RuntimeError) { Tools::StockRecommendations.new.recommendations({}) }

    page = { "title" => "T", "content_urls" => { "desktop" => { "page" => "u" } } }
    assert_equal({ title: "T", url: "u" }, Tools::Wikipedia.new.summary_fields(page))
  end
end
