# frozen_string_literal: true

require_relative "../test_helper"

# Finviz-backed answers: the MarketSentiment tool, and Finviz as a link in the
# StockInfo, StockDividends, StockRecommendations and news chains.
class TestMarketSentiment < Minitest::Test
  Tools = SQA::Advisor::Tools

  SNAPSHOT = {
    market_cap: "1.75B", p_e: "-", beta: "1.38", short_float: "15.98%", short_ratio: "4.02", short_interest: "25.47M",
    shs_float: "159.40M", insider_own: "42.75%", inst_own: "21.98%", earnings: "Nov 09 AMC", recom: "2.26",
    target_price: "351.83", dividend_ttm: "1.07 (0.32%)", payout: "11.81%", profit_margin: "-12890.20%"
  }.freeze

  def quote(snapshot: SNAPSHOT, ratings: [], news: [])
    SQA::Finviz::Quote.new(
      ticker: "DJT", company: "Trump Media & Technology Group Corp",
      categories: { sector: "Communication Services", industry: "Internet Content & Information", country: "USA" },
      snapshot: snapshot, description: "Social media.", peers: %w[RUM META], held_by: %w[VTI],
      ratings: ratings, news: news, fetched_at: Time.now,
      insider_trades: [{ insider: "McGurn Kevin", relationship: "Officer", date: Date.new(2026, 11, 23),
                         transaction: "Proposed Sale", cost: 3.98, shares: 7791.0, value: 30_997.0, shares_total: nil,
                         filed: "Nov 23 05:39 PM", filing_url: "https://www.sec.gov/x.xml" }]
    )
  end

  # The tool with Yahoo failing and Finviz answering the given quote.
  def with_finviz(tool, finviz = quote)
    tool.define_singleton_method(:quote_summary) { |*| raise "HTTP 429 Too Many Requests from Yahoo Finance" }
    tool.define_singleton_method(:search_news) { |*, **| raise "HTTP 429 Too Many Requests from Yahoo Finance" }
    tool.define_singleton_method(:finviz_quote) { |_symbol| finviz }
    tool
  end

  def test_market_sentiment_reports_positioning
    result = JSON.parse(with_finviz(Tools::MarketSentiment.new).execute(symbol: "djt", trades: 5))

    assert_equal "Finviz", result["source"]
    assert_equal "15.98%", result["short_float"]
    assert_equal "4.02", result["short_ratio_days"]
    assert_equal "42.75%", result["insider_ownership"]
    assert_equal "Nov 09 AMC", result["next_earnings"]
    assert_equal({ "insider" => "McGurn Kevin", "relationship" => "Officer", "date" => "2026-11-23",
                   "transaction" => "Proposed Sale", "cost" => 3.98, "shares" => 7791.0, "value" => 30_997.0,
                   "filing_url" => "https://www.sec.gov/x.xml" }, result["insider_trades"].first)
    assert_equal %w[RUM META], result["peers"]
  end

  def test_market_sentiment_leaves_out_what_finviz_does_not_have
    result = JSON.parse(with_finviz(Tools::MarketSentiment.new, quote(snapshot: { short_float: "-" })).execute(symbol: "DJT"))

    refute result.key?("short_float")
  end

  def test_market_sentiment_reports_a_finviz_failure
    tool = Tools::MarketSentiment.new
    tool.define_singleton_method(:finviz_quote) { |_symbol| raise RateLimitError, "Finviz rate limit" }

    assert_equal "Error fetching market sentiment for DJT: Finviz rate limit", tool.execute(symbol: "DJT")
  end

  def test_trade_limit
    tool = Tools::MarketSentiment.new

    assert_equal 10, tool.trade_limit(nil)
    assert_equal 25, tool.trade_limit("99")
  end

  def test_stock_info_falls_back_to_finviz_after_yahoo
    result = JSON.parse(with_finviz(Tools::StockInfo.new).execute(symbol: "DJT"))

    assert_equal "Finviz", result["source"]
    assert_equal "Communication Services", result["sector"]
    assert_equal "1.75B", result["market_cap"]
    assert_equal "1.38", result["beta"]
    refute result.key?("pe_ratio_ttm")
  end

  def test_stock_dividends_from_finviz
    result = JSON.parse(with_finviz(Tools::StockDividends.new).execute(symbol: "AAPL"))

    assert result["pays_dividend"]
    assert_equal "1.07 (0.32%)", result["dividend_ttm_and_yield"]
  end

  def test_recommendations_from_finviz_with_rating_changes
    change = { date: Date.new(2026, 11, 11), action: "Upgrade", analyst: "Acme", rating_change: "Hold → Buy",
               price_target: "$425", implied_upside: "+25.8%" }
    result = JSON.parse(with_finviz(Tools::StockRecommendations.new, quote(ratings: [change])).execute(symbol: "AAPL"))

    assert_equal "Finviz", result["source"]
    assert_in_delta 2.26, result["average_analyst_score"]
    assert_in_delta 351.83, result["target_price_mean"]
    assert_equal "2026-11-11", result["recent_analyst_actions"].first["date"]
  end

  def test_recommendations_without_coverage_move_on
    uncovered = quote(snapshot: { recom: "-", target_price: "-" })
    tool = with_finviz(Tools::StockRecommendations.new, uncovered)
    tool.define_singleton_method(:av_overview) { |_symbol| raise "no API key" }

    assert_match(/Finviz: shows no analyst coverage.*Alpha Vantage: no API key/, tool.execute(symbol: "DJT"))
  end

  def test_news_from_finviz_after_alpaca
    finviz = quote(news: [{ date: "2026-12-18", time: "09:39AM", headline: "DJT closes merger", source: "Wire" }])
    tool = with_finviz(Tools::StockNewsSentiment.new, finviz)
    tool.define_singleton_method(:alpaca_headlines) { |*| raise "no API keys" }
    tool.define_singleton_method(:classify_sentiment) { |_s, lines| lines.map { { "headline" => it, "sentiment" => "neutral" } } }
    result = JSON.parse(tool.execute(symbol: "DJT"))

    assert_equal "Finviz", result["source"]
    assert_equal "DJT closes merger", result["news_with_sentiment"].first["headline"]
  end
end
