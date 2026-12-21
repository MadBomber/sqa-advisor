# frozen_string_literal: true

require "test_helper"
require "stringio"

class TestCLI < Minitest::Test
  def cli(argv = [], env = {})
    SQA::Advisor::CLI.new(argv, out: StringIO.new, err: StringIO.new, env: env)
  end

  def test_defaults_to_no_color_when_not_a_tty
    refute cli.options[:color]
    assert_nil cli.options[:model] # robot_lab's configured model
  end

  def test_model_from_flag_beats_env
    assert_equal "x", cli(["-m", "x"], { "SQA_ADVISOR_MODEL" => "y" }).options[:model]
    assert_equal "y", cli([], { "SQA_ADVISOR_MODEL" => "y" }).options[:model]
  end

  def test_open_flag
    assert cli(["--open"]).options[:open]
    assert cli(["-o"]).options[:open]
    refute cli.options[:open]
  end

  def test_help_prints_usage_and_exits_zero
    out = StringIO.new
    status = SQA::Advisor::CLI.new(["-h"], out: out, err: StringIO.new, env: {}).run
    assert_equal 0, status
    assert_match(/Usage: sqa-advisor/, out.string)
  end

  def test_command_for
    c = cli
    assert_equal :exit, c.command_for(" Quit ")
    assert_equal :reset, c.command_for("reset")
    assert_nil c.command_for("compare HL to SLV")
  end

  def test_provider_from_flag_beats_env
    assert_equal "claude_code", cli(["--provider", "claude_code"], { "SQA_ADVISOR_PROVIDER" => "openai" }).options[:provider]
    assert_equal "openai", cli([], { "SQA_ADVISOR_PROVIDER" => " openai " }).options[:provider]
    assert_nil cli([], { "SQA_ADVISOR_PROVIDER" => "" }).options[:provider]
  end

  def test_fast_model_flag_and_env
    assert_equal %w[haiku claude_code], cli(["--fast-model", "claude_code/haiku"]).options.values_at(:fast_model, :fast_provider)
    assert_equal "gpt-4.1-mini", cli([], { "SQA_ADVISOR_FAST_MODEL" => "gpt-4.1-mini" }).options[:fast_model]
    assert_equal "x", cli(["-m", "x"]).options[:fast_model]
  end

  def test_mcp_server_flag
    assert_equal :mcp_server, cli(["--mcp-server"]).options[:action]
  end

  def test_model_may_name_its_provider
    spec = cli(["-m", "claude_code/haiku"]).options

    assert_equal %w[haiku claude_code], spec.values_at(:model, :provider)
    assert_equal %w[sonnet claude_code], cli([], { "SQA_ADVISOR_MODEL" => "claude_code/sonnet" }).options.values_at(:model, :provider)
  end

  def test_model_prefix_beats_the_provider_option
    assert_equal %w[gpt-4.1 openai], cli(["--provider", "claude_code", "-m", "openai/gpt-4.1"]).options.values_at(:model, :provider)
    assert_equal %w[sonnet claude_code], cli(["--provider", "claude_code", "-m", "sonnet"]).options.values_at(:model, :provider)
  end

  def test_banner_names_the_provider
    assert_includes cli(["-m", "sonnet", "--provider", "claude_code"]).banner, "Model: claude_code/sonnet"
    assert_includes cli(["-m", "test-model"]).banner, "Model: test-model"
    assert_includes cli.banner, "Model: robot_lab default"
  end

  def test_banner_shows_the_models_the_team_resolved
    c = cli
    c.instance_variable_set(:@agent, Struct.new(:models).new(%w[bedrock/anthropic.claude-sonnet-4-6 openai/gpt-4.1-mini]))

    assert_includes c.banner, "Model: bedrock/anthropic.claude-sonnet-4-6  ·  fast: openai/gpt-4.1-mini"
  end

  def test_banner_names_the_team
    assert_includes cli.banner, "planner → data_analyst, valuation_analyst, technician, forecaster → scout → writer"
  end

  def test_skills_are_on_unless_turned_off
    assert cli.options[:skills]
    refute cli(["--no-skills"]).options[:skills]
    refute cli([], { "SQA_ADVISOR_SKILLS" => "off" }).options[:skills]
    assert cli(["--skills"], { "SQA_ADVISOR_SKILLS" => "off" }).options[:skills]
    assert_includes cli.banner, "Skills: on (8)"
    assert_includes cli(["--no-skills"]).banner, "Skills: off"
  end

  def test_banner_shows_model_in_a_box
    lines = cli(["-m", "test-model"]).banner.lines.map(&:chomp)
    assert_equal 8, lines.size
    assert_includes lines[2], "Model: test-model"
    assert_equal 1, lines.map(&:size).uniq.size
  end
  KEYS = { "APCA_API_KEY_ID" => "id", "APCA_API_SECRET_KEY" => "secret" }.freeze

  # Stands in for StoreRefresh: hands out one report.
  class FakeRefresh
    def initialize(result) = @result = result

    def report = @result.tap { @result = nil }
  end

  # Stands in for the team, for a reset.
  class FakeAgent
    def reset = nil
  end

  def test_refresh_is_on_unless_turned_off
    assert cli.options[:refresh]
    refute cli(["--no-refresh"]).options[:refresh]
  end

  def test_banner_says_what_happens_to_the_market_store
    assert_includes cli([], KEYS).banner, "Market store: refreshing in the background"
    assert_includes cli(["--no-refresh"], KEYS).banner, "Market store: not refreshed (--no-refresh)"
    assert_includes cli.banner, "Market store: not refreshed (APCA_API_KEY_ID and APCA_API_SECRET_KEY not set)"
  end

  def test_the_refresh_result_is_shown_once_before_the_next_input
    out    = StringIO.new
    c      = SQA::Advisor::CLI.new([], out:, err: StringIO.new, env: KEYS)
    result = SQA::Advisor::StoreRefresh::Result.new(summary: "updated 3.", error: nil, seconds: 2.0)
    c.instance_variable_set(:@refresh, FakeRefresh.new(result))
    c.instance_variable_set(:@agent, FakeAgent.new)
    2.times { c.send(:dispatch, "reset") }

    assert_equal 1, out.string.scan("Market store refreshed in 2.0 s: updated 3.").size
  end
end
