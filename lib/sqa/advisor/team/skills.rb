# frozen_string_literal: true

module SQA
  module Advisor
    class Team
      # The team's skills: AgentSkills-format folders (skills/<name>/SKILL.md,
      # with name and description front matter) adapted from the analyst's
      # training manuals beside them. Each robot is given a fixed list of
      # skills (Member#skills, WRITER_SKILLS) as robot_lab template skills,
      # whose bodies robot_lab puts ahead of the robot's own prompt. A fixed
      # list rather than robot_lab's embedding-matched AgentSkills catalog:
      # each specialist always needs the same skills, and the catalog only
      # reads ~/.prompts/skills.
      module Skills
        DIR = File.expand_path("../skills", __dir__)

        # The writer's skills; the specialists' are in ROSTER.
        WRITER = %w[judgment-and-bias risk-management quantitative-evidence source-evaluation].freeze

        module_function

        # @return [Array<String>] every skill folder that holds a SKILL.md
        def names = Dir.glob(File.join(DIR, "*", "SKILL.md")).map { File.basename(File.dirname(it)) }.sort

        # A skill's prompt_manager id, relative to the prompts directory
        # (PM.parse adds the .md).
        #
        # @param name [String] the skill's folder
        # @return [Symbol]
        def id(name) = :"../skills/#{name}/SKILL"

        # @param names [Array<String>]
        # @return [Array<Symbol>, nil] robot_lab's skills option (nil for none)
        def ids(names) = (names.map { id(it) } if names.any?)

        # Whether skills are on: SQA_ADVISOR_SKILLS=off (or 0, false, no) turns them off.
        #
        # @param env [Hash]
        # @return [Boolean]
        def enabled?(env = ENV) = !%w[off 0 false no].include?(env["SQA_ADVISOR_SKILLS"].to_s.strip.downcase)
      end
    end
  end
end
