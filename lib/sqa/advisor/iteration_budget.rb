# frozen_string_literal: true

module SQA
  module Advisor
    # A brake on how many strategy evaluations one user request may trigger.
    #
    # An agent that is free to re-run a backtest until it likes the answer is
    # an overfitting machine: every extra try is another draw from the lucky
    # tail. So the limit lives in code, where a persuasive prompt cannot move
    # it. An identical repeat is refused too -- it can only return the same
    # numbers, so asking again signals a loop rather than progress.
    class IterationBudget
      DEFAULT_LIMIT = 3

      attr_reader :limit, :used

      def initialize(limit: Integer(ENV.fetch("SQA_ADVISOR_LAB_BUDGET", DEFAULT_LIMIT)))
        @limit = limit
        @used  = 0
        @seen  = []
      end

      # Start a fresh budget (called at the top of every user request).
      def reset
        @used = 0
        @seen = []
        self
      end

      def remaining = [limit - used, 0].max

      # @param signature [Object] identifies one evaluation (symbol, strategy, parameters...)
      # @return [String, nil] why the evaluation is refused, or nil when it may run
      def refusal(signature)
        if @seen.include?(signature)
          return "Refused: this exact evaluation already ran in this request and would return the same numbers. " \
                 "Report the result you already have."
        end
        return nil if remaining.positive?

        "Refused: the budget of #{limit} strategy evaluations for this request is spent. Report what you have, " \
          "state plainly that it is the result of #{limit} tries, and let the user decide whether to continue."
      end

      # Record that an evaluation ran.
      def spend(signature)
        @seen << signature
        @used += 1
        self
      end

      def status = "Strategy evaluations used in this request: #{used} of #{limit}."
    end
  end
end
