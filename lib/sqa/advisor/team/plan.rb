# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    class Team
      # The planner's decision for one request: which specialists work on
      # it, the symbols involved, and each specialist's brief.
      Plan = Data.define(:specialists, :symbols, :briefs) do
        # A plan that sends every specialist, for when the planner's reply
        # cannot be read: better a full answer than none.
        #
        # @param names [Array<String>]
        # @return [Plan]
        def self.everyone(names = Team.specialist_names) = new(specialists: names, symbols: [], briefs: {})

        # @param text [String] the planner's reply, a JSON object (fences tolerated)
        # @param names [Array<String>] the specialists that exist
        # @return [Plan] unknown specialist names dropped; everyone when unreadable
        def self.parse(text, names = Team.specialist_names)
          data = JSON.parse(text.to_s[/\{.*\}/m] || "")
          new(specialists: Array(data["specialists"]).map(&:to_s) & names,
              symbols: Array(data["symbols"]).map { it.to_s.upcase.strip }.reject(&:empty?),
              briefs: (data["briefs"].is_a?(Hash) ? data["briefs"] : {}).transform_keys(&:to_s))
        rescue JSON::ParserError
          everyone(names)
        end

        # @param name [String] a specialist
        # @return [Boolean] true when the plan sends it
        def include?(name) = specialists.include?(name.to_s)

        # The message one specialist gets.
        #
        # @param name [String] the specialist
        # @param request [String] the user's words
        # @return [String]
        def assignment(name, request)
          lines = ["The user's request:", request.to_s, ""]
          lines << "Symbols: #{symbols.join(', ')}" if symbols.any?
          lines << "Your brief: #{briefs.fetch(name.to_s, 'gather what the request needs from your tools.')}"
          lines.join("\n")
        end

        # @return [String] e.g. "data_analyst, technician" or "no specialists"
        def to_s = specialists.empty? ? "no specialists" : specialists.join(", ")
      end
    end
  end
end
