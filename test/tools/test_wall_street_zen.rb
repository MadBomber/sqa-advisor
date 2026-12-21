# frozen_string_literal: true

require_relative "../test_helper"

# The WallStreetZen tool over hand-built page props (as SQA::WallStreetZen
# normalizes them); no test reaches wallstreetzen.com.
class TestWallStreetZen < Minitest::Test
  Tools = SQA::Advisor::Tools

  OVERVIEW = {
    company: { industry_name: "Semiconductors" },
    insight: { zen_rating_grade: "B", zen_score: 87, safety_component_grade: "D", price: 137.77,
               fair_value: 229.054382, below_fair_value: true, price_earnings_ratio: 14.73475935, unrelated: 1 },
    recent_price: { date: Date.new(2026, 12, 18), price_change1w: 0.107347290833 },
    next_earnings_announcement_date: "", next_dividend_date: Date.new(2026, 12, 23)
  }.freeze

  FORECAST = {
    insight: { consensus: "Strong Buy", rating_count: 40, rating_buys: 8, target_price: 221.273,
               forecast_earnings_growth_rate: 0.3428913631, savings_rate: 0.0499 },
    analyst_ratings: [
      { locked: true, timestamp: Time.utc(2026, 12, 17, 9), rating: 1, price_target: 200.0, consensus: "Strong Buy",
        analyst_percentile: 97 },
      { locked: false, timestamp: Time.utc(2026, 12, 10, 7), action_rating: "Reiterates", rating_text: "Strong Buy",
        price_target: 250.0, price_target_prior: 250.0, firm_name: "Acme Research", analyst_name: "Jane Doe",
        analyst_slug: "jane-doe", analyst_percentile: 98 },
      { locked: false, timestamp: Time.utc(2026, 12, 9), rating_text: "Buy", price_target: 240.0,
        firm_name: "Acme Research", analyst_name: "Jane Doe", analyst_slug: "jane-doe" },
      { locked: false, timestamp: Time.utc(2026, 12, 8), rating_text: "Hold", price_target: 150.0,
        firm_name: "Gone Bank", analyst_name: "Sam Roe", analyst_slug: "sam-roe" }
    ],
    forecasted_earnings: [{ period_fiscal_year: 2027, period_end_date: Date.new(2027, 3, 31), earnings_per_share_mean: 9.8326,
                            earnings_per_share_high: 10.374, earnings_per_share_low: 9.1238, earnings_per_share_count: 68,
                            earnings_per_share_median: nil, last_revised_at: Date.new(2026, 12, 20) }],
    forecasted_revenue: [{ period_fiscal_year: 2027, sales_mean: 432_408.0, sales_count: 68 }]
  }.freeze

  ANALYST = {
    analyst: { name: "Jane Doe" }, total_ranked_analysts: 5592,
    analyst_ranking: { ranking: 153, percentile: 98, rating_count: 116, win_count: 52, loss_count: 64,
                       win_rate: 0.44827586, avg_return: 0.472752957, sharpe: 0.9138416 }
  }.freeze

  OWNERSHIP = {
    insight: { insider_shares_percentage: 0.073336831, net_insider_shares: -9_232_575 },
    top_shareholders: [{ rank: 1, shares: 1_620_984_207, value: 223_322_994_198.39, percentage_of_total: 0.0675,
                         shareholder_type: "insider", display_name: "Jen Hsun Huang" }]
  }.freeze

  PAGES = { overview: OVERVIEW, forecast: FORECAST, ownership: OWNERSHIP }.freeze

  # The tool answering from PAGES; analyst pages from ANALYST, except
  # "sam-roe", whose page fails. Records the analyst slugs asked for.
  def tool(asked = [])
    tool = Tools::WallStreetZen.new
    tool.define_singleton_method(:zen_page) { |_ticker, name| PAGES.fetch(name) }
    tool.define_singleton_method(:zen_analyst) do |slug|
      asked << slug
      slug == "sam-roe" ? raise(ApiError, "WallStreetZen has no page /analysts/sam-roe") : ANALYST
    end
    tool
  end

  def run_tool(asked = [], **args) = JSON.parse(tool(asked).execute(symbol: "nvda", **args))

  def test_default_sections
    result = run_tool

    assert_equal "NVDA", result["symbol"]
    assert_equal "WallStreetZen", result["source"]
    assert_equal %w[symbol source rating analysts forecast note], result.keys
  end

  def test_rating_section
    rating = run_tool(sections: "rating")["rating"]

    assert_equal({ "zen_rating_grade" => "B", "zen_score" => 87, "safety_component_grade" => "D" }, rating["zen_rating"])
    assert_equal({ "price" => 137.77, "fair_value" => 229.0544, "below_fair_value" => true, "pe" => 14.7348,
                   "fair_value_upside" => 0.6626 }, rating["valuation"])
    assert_equal({ "date" => "2026-12-18", "price_change1w" => 0.1073 }, rating["price_change"])
    assert_equal "Semiconductors", rating["industry"]
    assert_equal "2026-12-23", rating["next_dividend_date"]
    refute rating.key?("next_earnings_date")
  end

  def analysts(asked = []) = run_tool(asked, sections: "analysts")["analysts"]

  def test_analysts_consensus
    assert_equal({ "consensus" => "Strong Buy", "ratings" => 40, "buys" => 8, "target_price_mean" => 221.273 },
                 analysts["consensus"])
  end

  def test_locked_ratings_have_no_names
    locked, named = analysts["recent_ratings"]

    assert_equal({ "date" => "2026-12-17", "rating" => "Strong Buy", "price_target" => 200.0, "analyst_percentile" => 97,
                   "locked" => true }, locked)
    assert_equal "Acme Research", named["firm"]
    refute named.key?("locked")
  end

  def test_track_records_once_per_named_analyst
    asked = []
    jane = analysts(asked)["track_records"].first

    assert_equal %w[jane-doe sam-roe], asked
    assert_equal({ "analyst" => "Jane Doe", "rank" => 153, "percentile" => 98, "ratings" => 116, "wins" => 52,
                   "losses" => 64, "win_rate" => 0.4483, "average_return" => 0.4728, "sharpe" => 0.9138,
                   "total_ranked" => 5592, "firm" => "Acme Research" }, jane)
  end

  def test_an_unreadable_track_record_names_the_analyst
    assert_equal({ "analyst" => "Sam Roe", "error" => "WallStreetZen has no page /analysts/sam-roe" },
                 analysts["track_records"].last)
  end

  def test_ratings_limit_also_limits_track_records
    asked = []
    analysts = run_tool(asked, sections: "analysts", ratings: 2)["analysts"]

    assert_equal 2, analysts["recent_ratings"].size
    assert_equal %w[jane-doe], asked
  end

  def test_forecast_section
    forecast = run_tool(sections: "forecast")["forecast"]

    assert_equal({ "fiscal_year" => 2027, "period_end" => "2027-03-31", "mean" => 9.8326, "high" => 10.374,
                   "low" => 9.1238, "analysts" => 68, "revised" => "2026-12-20" }, forecast["earnings_per_share"].first)
    assert_equal({ "fiscal_year" => 2027, "mean" => 432_408.0, "analysts" => 68 }, forecast["revenue_millions"].first)
    assert_equal({ "earnings_growth" => 0.3429, "savings_rate" => 0.0499 }, forecast["growth"])
  end

  def test_ownership_section
    ownership = run_tool(sections: " Ownership ")["ownership"]

    assert_in_delta 0.0733, ownership["insider_share"]
    assert_equal(-9_232_575, ownership["net_insider_shares"])
    assert_equal "Jen Hsun Huang", ownership["top_shareholders"].first["display_name"]
    refute ownership["top_shareholders"].first.key?("rank")
  end

  def test_all_sections
    assert_equal %w[rating analysts forecast ownership], run_tool(sections: "all").keys[2..5]
  end

  def test_unknown_section_is_reported
    message = tool.execute(symbol: "NVDA", sections: "rating,short_interest")

    assert_equal "Error fetching WallStreetZen data for NVDA: unknown section short_interest; " \
                 "use rating, analysts, forecast, ownership or all", message
  end

  def test_a_site_failure_is_reported
    zen = Tools::WallStreetZen.new
    zen.define_singleton_method(:zen_page) { |*| raise RateLimitError, "WallStreetZen rate limit" }

    assert_equal "Error fetching WallStreetZen data for NVDA: WallStreetZen rate limit", zen.execute(symbol: "NVDA")
  end

  def test_rating_limit
    zen = Tools::WallStreetZen.new

    assert_equal 10, zen.rating_limit(nil)
    assert_equal 36, zen.rating_limit("99")
    assert_equal 1, zen.rating_limit("0")
  end

  def test_it_never_reaches_the_site_from_tests
    message = Tools::WallStreetZen.new.execute(symbol: "NVDA", sections: "rating")

    assert_match(/not reachable from tests/, message)
  end

  def test_the_data_analyst_has_it
    analyst = SQA::Advisor::Team::ROSTER.find { it.name == "data_analyst" }

    assert_includes analyst.tools, Tools::WallStreetZen
  end
end
