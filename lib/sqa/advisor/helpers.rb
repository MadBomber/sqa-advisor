# frozen_string_literal: true

module SQA
  module Advisor
    # Robots for the one-shot LLM calls some tools make of their own: the
    # technical-analysis prediction (prompts/predictor.md) and the news
    # sentiment classifier (prompts/sentiment.md). Each call builds a fresh
    # robot, so no history carries over. The model is the team's fast model
    # (Team sets it); without one, robot_lab's configured default.
    module Helpers
      class << self
        # @return [ModelSpec, nil]
        attr_accessor :model

        # @param template [Symbol] a template in lib/sqa/advisor/prompts
        # @param prompt [String]
        # @return [String] the robot's reply
        def ask(template, prompt) = robot(template).run(prompt).last_text_content.to_s

        # @param template [Symbol]
        # @return [RobotLab::Robot]
        def robot(template)
          Team.use_prompts!
          spec = model
          RobotLab.build(name: template.to_s, template: template, model: spec&.model,
                         provider: spec&.provider&.to_sym)
        end
      end
    end
  end
end
