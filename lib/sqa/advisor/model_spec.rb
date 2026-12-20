# frozen_string_literal: true

module SQA
  module Advisor
    # A model named as "provider/model" (anthropic/claude-sonnet-4-6,
    # openai/gpt-4.1, openrouter/anthropic/claude-sonnet-4), or a bare model
    # with the provider given separately (--provider). Either part may be
    # missing: robot_lab then uses its configured model or picks the
    # provider. The advisor only splits the name; robot_lab does the rest.
    #
    # The text before the first slash is the provider only when RubyLLM has
    # a provider of that name registered; otherwise the whole text is the
    # model, so an id with a slash of its own still works. A prefix beats
    # the separate provider.
    ModelSpec = Data.define(:model, :provider) do
      # @param text [String, nil] "provider/model", "model" or blank
      # @param fallback [String, Symbol, nil] the provider when the text names none
      # @param known [Array<String>] provider names a prefix may be
      # @return [ModelSpec]
      def self.parse(text, fallback = nil, known: known_providers)
        name     = text.to_s.strip
        provider = fallback.to_s.strip
        provider = nil if provider.empty?
        return new(model: nil, provider: provider) if name.empty?

        prefix, rest = name.split("/", 2)
        return new(model: rest, provider: prefix.downcase) if rest.to_s != "" && known.include?(prefix.downcase)

        new(model: name, provider: provider)
      end

      # @return [Array<String>] the providers RubyLLM has registered
      def self.known_providers = RubyLLM::Provider.providers.keys.map(&:to_s)

      # The CLI's model options resolved: :model/:provider for the team and
      # :fast_model/:fast_provider for the planner and tool helpers (the
      # team's model when no fast model is given).
      #
      # @param opts [Hash] raw :model, :fast_model and :provider
      # @return [Hash]
      def self.options(opts)
        main = parse(opts[:model], opts[:provider])
        fast = opts[:fast_model].to_s.strip.empty? ? main : parse(opts[:fast_model], opts[:provider])
        { model: main.model, provider: main.provider, fast_model: fast.model, fast_provider: fast.provider }
      end

      # @param options [Hash] resolved by .options
      # @param key [Symbol] :model or :fast_model
      # @return [ModelSpec]
      def self.of(options, key)
        new(model: options[key], provider: options[key == :model ? :provider : :fast_provider])
      end

      # @return [String] "provider/model", or just the model without a provider
      def to_s = [provider, model].compact.join("/")

      # @return [String] #to_s, or "robot_lab default" when no model is named
      def label = model ? to_s : "robot_lab default"
    end
  end
end
