# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    class Team
      # The planner's decision for one request: which specialists work on
      # it, the symbols involved, each specialist's brief, and whether the
      # scout looks for alternative stocks.
      #
      # alternatives is one of:
      # - "asked"    -- the user asked for other stocks to consider; the scout runs
      # - "consider" -- an investment opinion, where alternatives are worth a
      #                 look only if the stock shows warning signs (Team::Gate)
      # - "none"     -- no alternatives wanted
      Plan = Data.define(:specialists, :symbols, :briefs, :alternatives) do
        # @param alternatives [String] one of {Plan::ALTERNATIVES}; "none" by default
        def initialize(specialists:, symbols:, briefs:, alternatives: "none") = super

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
              briefs: (data["briefs"].is_a?(Hash) ? data["briefs"] : {}).transform_keys(&:to_s),
              alternatives: Plan.alternatives(data["alternatives"]))
        rescue JSON::ParserError
          everyone(names)
        end

        # @param value [Object] the planner's alternatives field
        # @return [String] one of {Plan::ALTERNATIVES}; "none" for anything else
        def self.alternatives(value)
          word = value.to_s.strip.downcase
          Plan::ALTERNATIVES.include?(word) ? word : "none"
        end

        # @param name [String] a specialist
        # @return [Boolean] true when the plan sends it
        def include?(name) = specialists.include?(name.to_s)

        # @return [Boolean] true when the user asked for alternatives
        def scout? = alternatives == "asked"

        # @return [Boolean] true when the scout looks for alternatives only on warning signs
        def consider? = alternatives == "consider"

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

        # @return [String] e.g. "data_analyst, technician + scout" or "no specialists"
        def to_s
          names = specialists.empty? ? "no specialists" : specialists.join(", ")
          return "#{names} + scout" if scout?

          consider? ? "#{names} + scout on warning signs" : names
        end
      end

      # The values a plan's alternatives may take.
      Plan::ALTERNATIVES = %w[asked consider none].freeze
    end
  end
end
