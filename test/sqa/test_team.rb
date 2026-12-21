# frozen_string_literal: true

require "test_helper"
require "stringio"

class TestTeam < Minitest::Test
  Team = SQA::Advisor::Team
  Plan = Team::Plan
  SPEC = SQA::Advisor::ModelSpec.new(model: "claude-haiku-4-5-20251001", provider: "anthropic")

  # A reply as a robot's run returns it.
  Reply = Struct.new(:last_text_content)

  # Stands in for SimpleFlow::Result in a network step.
  def flow(message, context = {})
    SimpleFlow::Result.new(nil, context: { run_params: { message: message }, **context })
  end

  # Robots build a RubyLLM chat, which needs a configured key (never a request).
  def setup
    @saved_key = RubyLLM.config.anthropic_api_key
    RubyLLM.config.anthropic_api_key ||= "test-key"
  end

  def teardown
    RubyLLM.config.anthropic_api_key = @saved_key
    SQA::Advisor::Helpers.model = nil
  end

  def team(**) = Team.new(model: SPEC, **)

  # --- plan ------------------------------------------------------------------------

  def test_plan_parses_the_planners_json
    plan = Plan.parse(<<~JSON)
      ```json
      {"specialists": ["technician", "astrologer"], "symbols": [" hl "], "briefs": {"technician": "RSI"}}
      ```
    JSON

    assert_equal %w[technician], plan.specialists
    assert_equal %w[HL], plan.symbols
    assert plan.include?(:technician)
    refute plan.include?("forecaster")
    assert_equal "technician", plan.to_s
  end

  def test_an_unreadable_plan_sends_everyone
    assert_equal Team.specialist_names, Plan.parse("I think we need the technician").specialists
    assert_equal Team.specialist_names, Plan.parse("{not json}").specialists
  end

  def test_an_empty_plan_sends_no_one
    plan = Plan.parse('{"specialists": [], "symbols": []}')

    assert_empty plan.specialists
    assert_equal "no specialists", plan.to_s
  end

  def test_assignment_carries_the_request_symbols_and_brief
    plan = Plan.new(specialists: %w[forecaster], symbols: %w[HL], briefs: { "forecaster" => "project 21 days" })
    text = plan.assignment("forecaster", "should I hold HL?")

    assert_match(/should I hold HL\?/, text)
    assert_match(/Symbols: HL/, text)
    assert_match(/Your brief: project 21 days/, text)
    assert_match(/Your brief: gather what the request needs/, plan.assignment("technician", "x"))
  end

  # --- roster and messages -----------------------------------------------------------

  def test_roster_tools_cover_the_registry_once
    assert_equal Team::TOOLS.uniq, Team::TOOLS
    assert_includes Team::TOOLS, SQA::Advisor::Tools::FairValue
    assert_equal 29, Team::TOOLS.size
    assert_includes Team::TOOLS, SQA::Advisor::Tools::RunScreen
  end

  def test_roster_text_lists_every_specialist
    text = Team.roster_text

    Team.specialist_names.each { assert_match(/^- #{it}: /, text) }
  end

  def test_every_template_exists
    %w[planner writer predictor sentiment].concat(Team::REPORTERS.map { it.template.to_s }).each do |name|
      assert File.exist?(File.join(Team::PROMPTS_DIR, "#{name}.md")), name
    end
  end

  def test_reports_keep_roster_order_and_skip_absent_specialists
    context = { forecaster: Reply.new("odds"), data_analyst: "data_analyst failed: boom", writer: Reply.new("x") }

    assert_equal [["data_analyst", "data_analyst failed: boom"], %w[forecaster odds]], Team.reports(context)
  end

  def test_writer_brief_with_and_without_reports
    assert_match(/### technician\nRSI 41/, Team.writer_brief("q", [["technician", "RSI 41"]]))
    assert_match(/No specialist was needed/, Team.writer_brief("hello", []))
  end

  def test_request_and_answer
    assert_equal "hi", Team.request(flow("hi"))
    assert_equal "done", Team.answer(SimpleFlow::Result.new(Reply.new("done")))
    assert_equal "", Team.answer(SimpleFlow::Result.new(nil))
  end

  # --- robots as network steps ------------------------------------------------------

  def test_planner_puts_its_plan_in_the_context_and_tells_the_observer
    observer = Struct.new(:plans) { def planned(plan) = plans << plan }.new([])
    planner  = team(observer:).planner
    planner.define_singleton_method(:run) { |_msg| Reply.new('{"specialists": ["technician"]}') }

    out = planner.call(flow("chart HL"))

    assert_equal %w[technician], out.context[:plan].specialists
    assert_equal %w[technician], observer.plans.first.specialists
  end

  def test_a_failing_planner_sends_everyone
    planner = team.planner
    planner.define_singleton_method(:run) { |_msg| raise "no model" }

    assert_equal Team.specialist_names, planner.call(flow("x")).context[:plan].specialists
  end

  def test_an_unchosen_specialist_does_nothing
    specialist = team.specialists.first
    specialist.define_singleton_method(:run) { |*| flunk "ran without being chosen" }
    before = flow("x", plan: Plan.new(specialists: [], symbols: [], briefs: {}))

    assert_same before, specialist.call(before)
  end

  def test_a_chosen_specialist_runs_with_its_tools_and_reports
    specialist = team.specialists.find { it.name == "technician" }
    specialist.define_singleton_method(:run) { |msg, tools:| Reply.new("#{tools}: #{msg.lines.first.strip}") }
    out = specialist.call(flow("chart HL", plan: Plan.new(specialists: %w[technician], symbols: [], briefs: {})))

    assert_equal "inherit: The user's request:", out.context[:technician].last_text_content
  end

  def test_a_failing_specialist_reports_its_failure
    specialist = team.specialists.first
    specialist.define_singleton_method(:run) { |*, **| raise ArgumentError, "bad" }

    assert_equal "data_analyst failed: ArgumentError: bad", specialist.call(flow("x")).context[:data_analyst]
  end

  def test_writer_answers_from_the_reports
    writer = team.writer
    writer.define_singleton_method(:run) { |msg| Reply.new(msg) }
    out = writer.call(flow("hold HL?", technician: Reply.new("RSI 41")))

    assert_match(/hold HL\?.*### technician\nRSI 41/m, Team.answer(out))
  end

  # --- the scout -------------------------------------------------------------------

  def test_plan_reads_the_alternatives_and_defaults_to_none
    asked = Plan.parse('{"specialists": ["technician"], "symbols": ["NVDA"], "alternatives": " Asked "}')

    assert_equal "asked", asked.alternatives
    assert asked.scout?
    assert_equal "technician + scout", asked.to_s
    consider = Plan.parse('{"specialists": [], "alternatives": "consider"}')
    assert_equal "consider", consider.alternatives
    refute consider.scout?
    assert_equal "none", Plan.parse('{"specialists": [], "alternatives": "maybe"}').alternatives
    assert_equal "none", Plan.everyone.alternatives
    assert_equal "none", Plan.new(specialists: [], symbols: [], briefs: {}).alternatives
  end

  def asked_plan = Plan.new(specialists: %w[technician], symbols: %w[NVDA], briefs: {}, alternatives: "asked")

  def test_the_scout_does_nothing_unless_asked
    scout = team.scout
    scout.define_singleton_method(:run) { |*, **| flunk "ran without being asked" }
    before = flow("x", plan: Plan.new(specialists: [], symbols: [], briefs: {}, alternatives: "consider"))

    assert_same before, scout.call(before)
  end

  def test_an_asked_scout_reads_the_reports_and_reports
    scout = team.scout
    scout.define_singleton_method(:run) { |msg, tools:| Reply.new("#{tools}|#{msg}") }
    out  = scout.call(flow("what else besides NVDA?", plan: asked_plan, technician: Reply.new("RSI 71")))
    text = out.context[:scout].last_text_content

    assert_match(/\Ainherit\|Symbols asked about: NVDA/, text)
    assert_match(/what else besides NVDA\?.*### technician\nRSI 71/m, text)
  end

  def test_the_scout_waits_for_a_running_refresh_and_says_so
    refresh = Struct.new(:waits) do
      def running? = true
      def wait(seconds) = waits << seconds
    end.new([])
    observer = Struct.new(:notes) { def notice(text) = notes << text }.new([])
    scout    = team(store_refresh: refresh).scout
    scout.observer = observer
    scout.define_singleton_method(:run) { |*, **| Reply.new("ok") }
    scout.call(flow("x", plan: asked_plan))

    assert_equal [Team::Scout::REFRESH_WAIT], refresh.waits
    assert_equal ["scout is waiting for the market store refresh"], observer.notes
  end

  def test_a_failing_scout_reports_its_failure
    scout = team.scout
    scout.define_singleton_method(:run) { |*, **| raise "no model" }

    assert_equal "scout failed: RuntimeError: no model", scout.call(flow("x", plan: asked_plan)).context[:scout]
  end

  def test_the_writer_reads_the_scouts_report_last
    context = { scout: Reply.new("try AMD"), technician: Reply.new("RSI 71") }

    assert_equal [["technician", "RSI 71"], ["scout", "try AMD"]], Team.reports(context)
  end

  def test_the_scout_has_its_own_tools
    names = team.scout.local_tools.map { it.name.split("--").last }

    assert_equal %w[peers screen_catalog run_screen correlation holdings store_tickers], names
  end

  def consider_plan = Plan.new(specialists: %w[technician], symbols: %w[NVDA], briefs: {}, alternatives: "consider")

  # A gate answering with the given reasons; a scout reporting its message.
  def gated_scout(reasons)
    observer = Struct.new(:notes) { def notice(text) = notes << text }.new([])
    scout    = team.scout
    scout.gate     = Struct.new(:found) { def reasons(_symbols) = found }.new(reasons)
    scout.observer = observer
    scout.define_singleton_method(:run) { |msg, **| Reply.new(msg) }
    [scout, observer]
  end

  def test_on_consider_the_scout_steps_in_on_warning_signs
    scout, observer = gated_scout(["NVDA has a Zen Rating of sell"])
    text = scout.call(flow("should I buy NVDA?", plan: consider_plan)).context[:scout].last_text_content

    assert_match(/did not ask for alternatives; these warning signs sent you:\n- NVDA has a Zen Rating of sell/, text)
    assert_equal ["scout steps in: NVDA has a Zen Rating of sell"], observer.notes
  end

  def test_on_consider_without_warning_signs_the_scout_stays_out
    scout, observer = gated_scout([])
    before = flow("should I buy NVDA?", plan: consider_plan)

    assert_same before, scout.call(before)
    assert_equal ["no warning signs; no alternatives"], observer.notes
  end

  def test_when_asked_the_gate_is_not_consulted
    scout, = gated_scout(["never read"])
    scout.gate.define_singleton_method(:reasons) { |*| flunk "consulted the gate" }

    refute_match(/warning signs/, scout.call(flow("x", plan: asked_plan)).context[:scout].last_text_content)
  end

  def test_the_team_gives_the_scout_a_gate
    assert_instance_of Team::Gate, team.scout.gate
  end

  def test_a_consider_plan_says_so
    assert_equal "technician + scout on warning signs", consider_plan.to_s
  end

  # --- the team --------------------------------------------------------------------

  def test_team_builds_one_robot_per_role_with_its_own_tools
    t = team

    assert_equal ["planner", *Team.specialist_names, "scout", "writer"], t.robot_names
    assert_empty t.planner.local_tools
    assert_empty t.writer.local_tools
    valuation = t.specialists.find { it.name == "valuation_analyst" }
    assert_equal(%w[fair_value calculator], valuation.local_tools.map { it.name.split("--").last })
    assert valuation.local_tools.all?(SQA::Advisor::GuardedTool)
  end

  def test_models_are_the_resolved_provider_and_model
    assert_equal ["anthropic/claude-haiku-4-5-20251001"] * 2, team.models
  end

  def test_team_sets_the_helpers_model_and_reset_rebuilds
    fast = SQA::Advisor::ModelSpec.new(model: "gpt-4.1-mini", provider: "openai")
    t    = team(fast:)
    old  = t.writer
    t.reset

    assert_equal fast, SQA::Advisor::Helpers.model
    refute_same old, t.writer
  end

  def test_observed_tools_report_their_calls
    calls    = []
    observer = Object.new
    observer.define_singleton_method(:planned) { |*| nil }
    observer.define_singleton_method(:tool_call) { |robot, name, args, &run| (calls << [robot, name, args]) && run.call }
    calc = team(observer:).specialists.find { it.name == "valuation_analyst" }.local_tools.last

    assert_equal "4", JSON.parse(calc.call(expression: "2+2"))["formatted"]
    assert_equal "valuation_analyst", calls.first.first
  end

  def test_user_mcp_tools_go_to_the_data_analyst
    tool = Class.new(RubyLLM::Tool) do
      description "fake"
      def name = "peekaboo_see"
      def execute = "ok"
    end.new
    mcp = Struct.new(:tools, :instructions).new([["peekaboo", tool]], "peekaboo: screen")
    t   = team(mcp:)

    assert_includes t.specialists.first.local_tools.map(&:name), "peekaboo_see"
    refute_includes t.specialists.last.local_tools.map(&:name), "peekaboo_see"
  end

  # --- skills ------------------------------------------------------------------------

  def system_prompt(robot) = robot.chat.messages.first.content.to_s

  def test_every_skill_named_exists_and_every_skill_is_used
    used = (Team::ROSTER.flat_map(&:skills) + Team::Skills::WRITER).uniq.sort

    assert_equal 8, Team::Skills.names.size
    assert_equal Team::Skills.names, used
  end

  def test_each_skill_has_agentskills_front_matter
    Team::Skills.names.each do |name|
      skill = RobotLab::AgentSkill.new(File.join(Team::Skills::DIR, name, "SKILL.md"))

      assert_equal name, skill.name
      refute_empty skill.description
    end
  end

  def test_robots_get_their_skills_ahead_of_their_own_prompt
    t      = team(skills: true)
    prompt = system_prompt(t.specialists.find { it.name == "technician" })

    assert_match(/# Skill: Technical Analysis/, prompt)
    assert_match(/# Skill: Risk Management/, prompt)
    refute_match(/# Skill: Reading Financial Statements/, prompt)
    assert_operator prompt.index("# Skill:"), :<, prompt.index("You are the technician")
    assert_match(/# Skill: Judgment and Bias/, system_prompt(t.writer))
    refute_match(/# Skill:/, system_prompt(t.planner))
  end

  def test_every_specialist_is_built_with_its_own_prompt
    [true, false].each do |skills|
      team(skills:).specialists.each do |robot|
        assert_match(/You are the #{robot.name.tr('_', ' ')} of an investment-analysis team/, system_prompt(robot),
                     "#{robot.name} (skills: #{skills})")
      end
    end
  end

  def test_only_the_data_analyst_gets_mcp_notes_and_never_nil
    analyst, technician = Team::ROSTER.values_at(0, 2)
    mcp = Struct.new(:instructions).new(nil)

    assert_equal({ mcp_notes: "" }, Team.template_context(analyst, mcp))
    assert_empty Team.template_context(technician, mcp)
  end

  def test_skills_can_be_turned_off
    t = team(skills: false)

    refute t.skills
    assert_nil t.writer.skills
    refute_match(/# Skill:/, system_prompt(t.writer))
    assert_match(/You are the technician/, system_prompt(t.specialists.find { it.name == "technician" }))
  end

  def test_skills_ids_and_switch
    assert_equal :'../skills/risk-management/SKILL', Team::Skills.id("risk-management")
    assert_nil Team::Skills.ids([])
    assert Team::Skills.enabled?({})
    refute Team::Skills.enabled?({ "SQA_ADVISOR_SKILLS" => "Off" })
    assert Team::Skills.enabled?({ "SQA_ADVISOR_SKILLS" => "on" })
  end
end

class TestTeamReporter < Minitest::Test
  def reporter(out = StringIO.new)
    SQA::Advisor::Terminal::TeamReporter.new(out:, painter: SQA::Advisor::Terminal::Painter.new(enabled: false))
  end

  def test_planned_and_notice_print_a_plan_line
    out = StringIO.new
    reporter(out).planned(SQA::Advisor::Team::Plan.new(specialists: %w[technician], symbols: [], briefs: {}))
    reporter(out).notice("planner failed")

    assert_equal ["  ▸ plan · technician", "  ▸ plan · planner failed"], out.string.lines.map(&:chomp)
  end

  def test_tool_call_prints_one_whole_line_with_the_robot
    out    = StringIO.new
    result = reporter(out).tool_call("technician", "sqa--advisor--tools--risk_metrics", { symbol: "HL" }) { "{}" }

    assert_equal "{}", result
    assert_match(/\A  ⚙ technician · Risk Metrics · HL ✓ \d+\.\ds\n\z/, out.string)
  end

  def test_a_failed_tool_call_shows_the_reason
    out = StringIO.new
    reporter(out).tool_call("data_analyst", "stock_info", {}) { "Error: Too Many Requests" }

    assert_match(/✗ Too Many Requests/, out.string)
  end

  def test_a_raising_tool_call_is_reported_and_reraised
    out = StringIO.new

    assert_raises(RuntimeError) { reporter(out).tool_call("forecaster", "crystal_ball", {}) { raise "boom" } }
    assert_match(/forecaster · Crystal Ball ✗ boom/, out.string)
  end
end

class TestHelpers < Minitest::Test
  def test_ask_runs_a_fresh_robot_on_the_template
    seen  = []
    robot = Object.new
    robot.define_singleton_method(:run) { |prompt| (seen << prompt) && Struct.new(:last_text_content).new("ok") }
    helpers = SQA::Advisor::Helpers
    helpers.stub(:robot, ->(template) { (seen << template) && robot }) do
      assert_equal "ok", helpers.ask(:sentiment, "classify")
    end

    assert_equal [:sentiment, "classify"], seen
  end

  def test_robot_uses_the_helpers_model_and_template
    saved = RubyLLM.config.anthropic_api_key
    RubyLLM.config.anthropic_api_key ||= "test-key"
    SQA::Advisor::Helpers.model = SQA::Advisor::ModelSpec.new(model: "claude-haiku-4-5-20251001", provider: "anthropic")
    robot = SQA::Advisor::Helpers.robot(:predictor)

    assert_equal "predictor", robot.name
    assert_match(/quantitative analyst/, robot.chat.messages.first.content.to_s)
  ensure
    SQA::Advisor::Helpers.model = nil
    RubyLLM.config.anthropic_api_key = saved
  end
end
