# frozen_string_literal: true

require_relative "../test_helper"

class TestFairValue < Minitest::Test
  TOOL    = SQA::Advisor::Tools::FairValue
  FIXTURE = File.expand_path("../fixtures/example_co.json", __dir__)
  TODAY   = Date.new(2026, 12, 20)

  def setup
    @tool = TOOL.new
    @fin  = SQA::FV::Financials.from_h(JSON.parse(File.read(FIXTURE)))
  end

  # The tool with its statement fetch replaced by the fixture; records the calls.
  def stubbed_tool(fin = @fin)
    calls = []
    @tool.define_singleton_method(:financials) do |symbol, source|
      calls << [symbol, source]
      fin
    end
    [@tool, calls]
  end

  def test_execute_summarizes_every_model_that_fits
    tool, calls = stubbed_tool
    result = JSON.parse(tool.execute(symbol: "exco"))

    assert_equal [["EXCO", :edgar]], calls
    assert_equal "EXCO", result["symbol"]
    assert_match(/Educational use only/, result["data_notice"])
    graham = result["results"].find { it["model"] == "graham_number" }

    assert_equal "ok", graham["status"]
    assert_kind_of Numeric, graham["value"]
    assert_kind_of Numeric, graham["upside_pct"]
    refute result.key?("explanations")
  end

  def test_execute_runs_the_named_models_with_overrides_and_explanations
    tool, = stubbed_tool
    result = JSON.parse(tool.execute(symbol: "EXCO", models: "dcf_perpetuity, piotroski",
                                     explain: "dcf_perpetuity", assumptions: "growth=0.05", source: "fmp"))

    assert_equal(%w[dcf_perpetuity piotroski], result["results"].map { it["model"] })
    growth = result["results"].first["assumptions"].find { it["name"] == "growth" }

    assert_equal({ "name" => "growth", "value" => 0.05, "source" => "user" }, growth)
    assert_equal ["dcf_perpetuity"], result["explanations"].keys
    assert_match(/growth/, result["explanations"]["dcf_perpetuity"])
  end

  def test_execute_lists_the_models_without_fetching
    tool, calls = stubbed_tool
    models = JSON.parse(tool.execute(symbol: "X", models: "list"))["models"]

    assert_empty calls
    assert_includes models.map { it["key"] }, "piotroski"
    assert_equal SQA::FV.models.size, models.size
  end

  def test_execute_reports_bad_arguments_before_fetching
    tool, calls = stubbed_tool

    assert_match(/Error valuing EXCO: unknown model: nope/, tool.execute(symbol: "EXCO", models: "nope"))
    assert_match(/unknown assumption: bogus/, tool.execute(symbol: "EXCO", assumptions: "bogus=1"))
    assert_match(/unknown source 'yahoo'/, tool.execute(symbol: "EXCO", source: "yahoo"))
    assert_empty calls
  end

  def test_execute_reports_a_source_failure
    @tool.define_singleton_method(:financials) { |*| raise SQA::FV::SourceError, "SEC_USER_AGENT is not set" }

    assert_equal "Error valuing HL: SEC_USER_AGENT is not set", @tool.execute(symbol: "hl")
  end

  def test_financials_refreshes_prices_and_reads_through_the_store
    refreshed = []
    @tool.define_singleton_method(:refresh_prices) { |symbol| refreshed << symbol }
    received = nil
    fetch = lambda do |symbol, **options|
      received = [symbol, options]
      @fin
    end

    SQA::FV.stub(:financials, fetch) { assert_same @fin, @tool.financials("EXCO", :edgar) }
    assert_equal ["EXCO"], refreshed
    assert_equal "EXCO", received[0]
    assert_equal :edgar, received[1][:source]
    assert_same @tool.market_store, received[1][:market]
  end

  def test_a_failed_price_refresh_is_not_fatal
    @tool.define_singleton_method(:refresh_prices) { |_| raise SQA::DataFetchError, "rate limited" }

    refute @tool.fresh_price("EXCO")
  end

  def test_model_keys
    assert_equal :all, TOOL.model_keys(nil)
    assert_equal :all, TOOL.model_keys("ALL")
    assert_equal %i[wacc capm], TOOL.model_keys("wacc, capm")
    assert_equal %i[wacc], TOOL.model_keys(["wacc"])
    assert_raises(SQA::FV::UnknownModel) { TOOL.model_keys("nope") }
  end

  def test_explain_keys_only_names_models_that_ran
    report = SQA::FV.analyze(@fin, models: %i[wacc capm], today: TODAY)

    assert_empty TOOL.explain_keys(nil, report)
    assert_empty TOOL.explain_keys("none", report)
    assert_equal %i[wacc capm], TOOL.explain_keys("all", report)
    assert_equal %i[capm], TOOL.explain_keys("capm,piotroski", report)
  end

  def test_overrides_coerce_each_assumption_to_its_type
    assert_equal({ growth: 0.06, years: 7, discounting: :days },
                 TOOL.overrides("growth=0.06, years=7,discounting=days"))
    assert_empty TOOL.overrides(nil)
    assert_equal({ growth: 0.1 }, TOOL.overrides({ "growth" => 0.1 }))
    assert_raises(ArgumentError) { TOOL.overrides("growth") }
  end

  def test_statement_source
    assert_equal :edgar, TOOL.statement_source(nil)
    assert_equal :fmp, TOOL.statement_source(" FMP ")
    assert_raises(ArgumentError) { TOOL.statement_source("yahoo") }
  end

  def test_result_summary_names_missing_inputs_and_table_rows
    report = SQA::FV.analyze(@fin, models: %i[margin_analysis], today: TODAY)
    margins = TOOL.result_summary(report.results.first)

    assert_equal :table, margins[:unit]
    refute_empty margins[:table]

    thin = SQA::FV::Financials.from_h(JSON.parse(File.read(FIXTURE)).merge("periods" => []))
    graham = TOOL.result_summary(SQA::FV.run(:graham_number, thin, today: TODAY))

    assert_equal :insufficient_data, graham[:status]
    refute_empty graham[:missing]
  end

  def test_assumption_summary_shows_reason_and_clamp
    clamped = SQA::FV::Assumption.new(name: :growth, value: 0.25, source: :derived, description: "g",
                                      raw: 0.4123456, clamp: 0.0..0.25, reason: "5y revenue CAGR")

    assert_equal({ name: :growth, value: 0.25, source: :derived, reason: "5y revenue CAGR", clamped_from: 0.4123 },
                 TOOL.assumption(clamped))
  end

  def test_rounding_and_percent
    assert_in_delta 1234.57, TOOL.rounded(1234.5678)
    assert_in_delta 0.1235, TOOL.rounded(0.123456)
    assert_equal "x", TOOL.rounded("x")
    assert TOOL.rounded(Float::INFINITY).infinite?
    assert_in_delta 12.35, TOOL.percent(0.12345)
    assert_nil TOOL.percent(nil)
  end

  def test_registered_with_the_agent
    assert_includes SQA::Advisor::Team::TOOLS, TOOL
  end
end
