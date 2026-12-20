# frozen_string_literal: true

require "test_helper"

class TestModelSpec < Minitest::Test
  Spec  = SQA::Advisor::ModelSpec
  KNOWN = %w[anthropic openai openrouter claude_code].freeze

  def parse(text, fallback = nil) = Spec.parse(text, fallback, known: KNOWN)

  def test_a_known_prefix_is_the_provider
    assert_equal Spec.new(model: "sonnet", provider: "claude_code"), parse("claude_code/sonnet")
    assert_equal Spec.new(model: "gpt-4.1", provider: "openai"), parse(" OpenAI/gpt-4.1 ")
  end

  def test_only_the_first_slash_splits
    assert_equal Spec.new(model: "anthropic/claude-sonnet-4", provider: "openrouter"),
                 parse("openrouter/anthropic/claude-sonnet-4")
  end

  def test_an_unknown_prefix_is_part_of_the_model
    assert_equal Spec.new(model: "meta-llama/llama-4", provider: nil), parse("meta-llama/llama-4")
    assert_equal Spec.new(model: "claude_code/", provider: nil), parse("claude_code/")
  end

  def test_the_fallback_provider_applies_only_without_a_prefix
    assert_equal Spec.new(model: "sonnet", provider: "claude_code"), parse("sonnet", :claude_code)
    assert_equal Spec.new(model: "gpt-4.1", provider: "openai"), parse("openai/gpt-4.1", "claude_code")
    assert_equal Spec.new(model: "claude-sonnet-4-6", provider: nil), parse("claude-sonnet-4-6")
  end

  def test_known_providers_are_the_ones_rubyllm_registered
    known = Spec.known_providers

    assert_includes known, "anthropic"
    assert_includes known, "claude_code" # registered by its provider gem
  end

  def test_blank_text_names_no_model
    assert_equal Spec.new(model: nil, provider: "openai"), parse("  ", "openai")
    assert_equal Spec.new(model: nil, provider: nil), parse(nil, " ")
  end

  def test_options_resolve_the_team_and_fast_models
    opts = Spec.options(model: "openai/gpt-4.1", fast_model: "gpt-4.1-mini", provider: "openai")

    assert_equal({ model: "gpt-4.1", provider: "openai", fast_model: "gpt-4.1-mini", fast_provider: "openai" }, opts)
    assert_equal Spec.new(model: "gpt-4.1-mini", provider: "openai"), Spec.of(opts, :fast_model)
  end

  def test_the_fast_model_defaults_to_the_team_model
    opts = Spec.options(model: "anthropic/claude-sonnet-4-6", fast_model: nil, provider: nil)

    assert_equal %w[claude-sonnet-4-6 anthropic], opts.values_at(:fast_model, :fast_provider)
  end

  def test_label_names_the_default_when_no_model_is_given
    assert_equal "robot_lab default", Spec.new(model: nil, provider: nil).label
    assert_equal "openai/gpt-4.1", Spec.new(model: "gpt-4.1", provider: "openai").label
  end

  def test_to_s
    assert_equal "claude_code/sonnet", Spec.new(model: "sonnet", provider: "claude_code").to_s
    assert_equal "claude-sonnet-4-6", Spec.new(model: "claude-sonnet-4-6", provider: nil).to_s
  end
end
