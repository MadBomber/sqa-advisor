# frozen_string_literal: true

require "date"

module SQA
  module Advisor
    # The advisor as a robot_lab team. Each request runs one network:
    #
    #   planner  ->  data_analyst, valuation_analyst, technician, forecaster  ->  scout  ->  writer
    #                (in parallel; only those the plan names do any work)       (when asked)
    #
    # The planner (no tools) reads the request and names the specialists it
    # needs with a brief for each. Each specialist has only its own tools
    # (ROSTER) and writes a report. When the plan's alternatives are "asked",
    # the scout (SCOUT) reads those reports and suggests other stocks to
    # consider; on an investment opinion ("consider") it does so only when
    # the gate (Gate) finds warning signs on a stock asked about. The writer (no tools) answers from the reports and streams
    # the answer. Every robot keeps its chat across requests, so follow-up
    # questions have their context.
    #
    # Prompts are robot_lab templates in lib/sqa/advisor/prompts/. Models
    # and providers belong to robot_lab: each robot is built with the model
    # and provider it is given, or robot_lab's configured default.
    class Team
      PROMPTS_DIR = File.expand_path("prompts", __dir__)
      NETWORK     = "sqa_advisor"

      # Points robot_lab's templates (prompt_manager) at the advisor's prompts.
      # robot_lab's config is loaded first: loading it sets prompt_manager's
      # directory to its own template_path.
      def self.use_prompts!
        RobotLab.config
        PM.configure { it.prompts_dir = PROMPTS_DIR }
      end

      # Points robot_lab at the advisor's prompts and sets the model the
      # tools' helper robots use.
      #
      # @param fast [ModelSpec]
      # @return [void]
      def self.prepare!(fast)
        use_prompts!
        Helpers.model = fast
      end

      # @param result [SimpleFlow::Result]
      # @return [String] the user's request, as the network run was given it
      def self.request(result) = result.context.dig(:run_params, :message).to_s

      # @param context [Hash] a network result's context
      # @return [Array<Array(String, String)>] each robot that reported, with its report text
      def self.reports(context)
        REPORTERS.filter_map do |member|
          report = context[member.name.to_sym]
          next unless report

          [member.name, report.respond_to?(:last_text_content) ? report.last_text_content.to_s : report.to_s]
        end
      end

      # The writer's message: the request and the reports.
      #
      # @param request [String]
      # @param reports [Array<Array(String, String)>]
      # @return [String]
      def self.writer_brief(request, reports)
        body = if reports.empty?
                 "No specialist was needed for this request."
               else
                 "Specialist reports:\n\n#{reports.map { |name, text| "### #{name}\n#{text}" }.join("\n\n")}"
               end
        "The user's request:\n#{request}\n\n#{body}"
      end

      # The scout's message: the request, the symbols, the warning signs
      # that sent it (when the user did not ask) and every report so far.
      #
      # @param plan [Plan]
      # @param result [SimpleFlow::Result] in the scout's step
      # @param warnings [Array<String>] the gate's reasons; empty when the user asked
      # @return [String]
      def self.scout_brief(plan, result, warnings = [])
        symbols = plan.symbols.empty? ? "" : "Symbols asked about: #{plan.symbols.join(', ')}\n\n"
        "#{symbols}#{warning_text(warnings)}#{writer_brief(request(result), reports(result.context))}"
      end

      # @param warnings [Array<String>]
      # @return [String] the warning signs the scout's message opens with; empty for none
      def self.warning_text(warnings)
        return "" if warnings.empty?

        "The user did not ask for alternatives; these warning signs sent you:\n" \
          "#{warnings.map { "- #{it}" }.join("\n")}\n\n"
      end

      # @param result [SimpleFlow::Result] in the writer's step
      # @return [String] the writer's message: the request and every report in the context
      def self.writer_message(result) = writer_brief(request(result), reports(result.context))

      # A robot's reply stored under its name and passed on as the step's value.
      #
      # @param result [SimpleFlow::Result]
      # @param name [String] the robot
      # @param reply [RobotLab::RobotResult]
      # @return [SimpleFlow::Result]
      def self.record(result, name, reply) = result.with_context(name.to_sym, reply).continue(reply)

      # @param result [SimpleFlow::Result] a network run's result
      # @return [String] the writer's answer
      def self.answer(result)
        value = result.value
        value.respond_to?(:last_text_content) ? value.last_text_content.to_s : value.to_s
      end

      # @param planner [Planner]
      # @param specialists [Array<Specialist>]
      # @param scout [Scout]
      # @param writer [Writer]
      # @return [RobotLab::Network]
      def self.network(planner, specialists, scout, writer)
        names = specialists.map { it.name.to_sym }
        RobotLab.create_network(name: NETWORK) do
          task :planner, planner, depends_on: :none
          specialists.each { |robot| task robot.name.to_sym, robot, depends_on: [:planner] }
          task :scout, scout, depends_on: names
          task :writer, writer, depends_on: [:scout]
        end
      end

      # @param model [ModelSpec] the specialists' and writer's model (nil model: robot_lab's default)
      # @param fast [ModelSpec] the planner's and the tools' helper robots' model
      # @param mcp [McpServers] the user's MCP servers; their tools go to the data analyst
      # @param observer [#planned, #tool_call, nil] hears about plans and tool calls
      # @param skills [Boolean] give the robots their skills (Team::Skills); false to compare without
      # @param store_refresh [StoreRefresh, StoreRefresh::Off, nil] the startup refresh the scout waits for
      def initialize(model: ModelSpec.new(model: nil, provider: nil), fast: model, mcp: McpServers.new([]),
                     observer: nil, skills: Skills.enabled?, store_refresh: nil)
        Team.prepare!(fast)
        @models        = { main: model, fast: fast }
        @mcp           = mcp
        @observer      = observer
        @skills        = skills
        @store_refresh = store_refresh
        @sink          = nil
        @planner, @specialists, @scout, @writer, @network = build
      end

      attr_reader :skills, :mcp, :planner, :specialists, :scout, :writer, :network

      # @return [FailureGuard] the one guard every robot's tools share
      def failure_guard = @failure_guard ||= FailureGuard.new

      # Runs the network on one request. Each request starts with a fresh
      # strategy-evaluation budget, new-ticker allowance and failure count.
      #
      # @param input [String]
      # @yield [RubyLLM::Chunk] the writer's answer as it streams
      # @return [String] the answer
      def ask(input, &block)
        Tools::StrategyLab.budget.reset
        Tools::StoreTickers.reset
        failure_guard.reset
        @sink = block
        Team.answer(@network.run(message: input))
      ensure
        @sink = nil
      end

      # Starts a new conversation: fresh robots, empty chats.
      def reset = (@planner, @specialists, @scout, @writer, @network = build)

      # @return [Array(String, String)] the writer's and the planner's model as
      #   RubyLLM resolved them, e.g. "bedrock/anthropic.claude-sonnet-4-6"
      def models = [@writer, @planner].map { Team.model_name(it.chat.model) }

      # A member's template parameters beyond today. prompt_manager counts a
      # nil value as a missing required parameter, and a robot whose template
      # is missing one is built with no system prompt: so only the member that
      # declares mcp_notes gets it, and always as a String.
      #
      # @param member [Member]
      # @param mcp [McpServers]
      # @return [Hash]
      def self.template_context(member, mcp) = member.user_mcp ? { mcp_notes: mcp.instructions.to_s } : {}

      # @param model [RubyLLM::Model::Info]
      # @return [String] provider/id
      def self.model_name(model) = "#{model.provider}/#{model.id}"

      # @return [Array<String>] every robot's name, in running order
      def robot_names = [@planner, *@specialists, @scout, @writer].map(&:name)

      private

      # @return [Array(Planner, Array<Specialist>, Scout, Writer, RobotLab::Network)]
      def build
        planner     = robot(Planner, "planner", :fast, context: { roster: Team.roster_text })
        specialists = ROSTER.map { specialist(it) }
        scout       = scout_robot
        writer      = robot(Writer, "writer", :main, skills: skill_ids(Skills::WRITER),
                                                      on_content: ->(chunk) { @sink&.call(chunk) })
        [planner, specialists, scout, writer, Team.network(planner, specialists, scout, writer)]
      end

      # @return [Scout] with the startup refresh to wait for and its gate
      def scout_robot
        specialist(SCOUT, Scout).tap do |robot|
          robot.store_refresh = @store_refresh
          robot.gate          = Gate.new
        end
      end

      def specialist(member, klass = Specialist)
        robot(klass, member.name, :main, template: member.template, local_tools: tools_for(member),
                                         skills: skill_ids(member.skills),
                                         context: Team.template_context(member, @mcp))
      end

      # @param role [Symbol] :main or :fast, the model the robot runs on
      # @param options [Hash] more RobotLab::Robot options; :context adds to the template's
      def robot(klass, name, role, **options)
        spec    = @models.fetch(role)
        context = { today: Date.today.iso8601, **options.delete(:context).to_h }
        klass.new(name: name, template: name.to_sym, model: spec.model, provider: spec.provider&.to_sym,
                  **options, context: context).tap { it.observer = @observer }
      end

      # @param names [Array<String>] skill folders
      # @return [Array<Symbol>, nil] robot_lab's skills option (nil when skills are off)
      def skill_ids(names) = (Skills.ids(names) if @skills)

      # A member's tools: guarded (FailureGuard) and reported (observer),
      # plus the user's MCP tools for the member that takes them.
      def tools_for(member)
        own   = member.tools.map { GuardedTool.wrap(it.new, failure_guard) }
        users = member.user_mcp ? @mcp.tools.map { |server, tool| GuardedTool.wrap(tool, failure_guard, source: "#{server} (MCP)") } : []
        (own + users).map { ReportedTool.wrap(it, member.name, @observer) }
      end
    end
  end
end
