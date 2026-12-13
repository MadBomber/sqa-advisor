# frozen_string_literal: true

require "test_helper"
require "stringio"

class TestCLI < Minitest::Test
  def cli(argv = [], env = {})
    SQA::Advisor::CLI.new(argv, out: StringIO.new, err: StringIO.new, env: env)
  end

  def test_defaults_to_no_color_when_not_a_tty
    refute cli.options[:color]
    assert_equal SQA::Advisor::CLI::DEFAULT_MODEL, cli.options[:model]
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

  def test_missing_api_key_exits_one
    err = StringIO.new
    assert_equal 1, SQA::Advisor::CLI.new([], out: StringIO.new, err: err, env: {}).run
    assert_match(/No API key/, err.string)
  end

  def test_command_for
    c = cli
    assert_equal :exit, c.command_for(" Quit ")
    assert_equal :reset, c.command_for("reset")
    assert_nil c.command_for("compare HL to SLV")
  end

  def test_banner_shows_model_in_a_box
    lines = cli(["-m", "test-model"]).banner.lines.map(&:chomp)
    assert_equal 5, lines.size
    assert_includes lines[2], "Model: test-model"
    assert_equal 1, lines.map(&:size).uniq.size
  end
end
