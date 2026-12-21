# frozen_string_literal: true

module SQA
  module Advisor
    class Team
      # The team's robots are RobotLab robots whose network step (#call)
      # builds its own message. By default a robot in a network takes the
      # previous robot's output as its message; here every robot works from
      # the user's request, which stays in the run's params.
      #
      # The observer (Terminal::TeamReporter, or nil) hears about the plan
      # (#planned, #notice) and each tool call (#tool_call).
      class Planner < RobotLab::Robot
        attr_accessor :observer

        # Runs the planner on the request and puts its Plan in the context.
        # A planner that fails sends every specialist.
        #
        # @param result [SimpleFlow::Result]
        # @return [SimpleFlow::Result]
        def call(result)
          reply = run(Team.request(result))
          plan  = Plan.parse(reply.last_text_content)
          observer&.planned(plan)
          Team.record(result.with_context(:plan, plan), name, reply)
        rescue StandardError => e
          observer&.notice("planner failed (#{e.message}); asking every specialist")
          result.with_context(:plan, Plan.everyone)
        end
      end

      # A specialist works only when the plan names it; otherwise its step
      # passes the result through untouched, so it costs nothing. (Each
      # specialist is a regular step rather than a robot_lab optional task:
      # the writer depends on all of them, and SimpleFlow skips a step that
      # depends on an optional task that was not activated.)
      class Specialist < RobotLab::Robot
        attr_accessor :observer

        # @param result [SimpleFlow::Result]
        # @return [SimpleFlow::Result] with this robot's report under its name
        def call(result)
          plan = result.context[:plan] || Plan.everyone
          return result unless plan.include?(name)

          Team.record(result, name, run(plan.assignment(name, Team.request(result)), tools: :inherit))
        rescue StandardError => e
          result.with_context(name.to_sym, "#{name} failed: #{e.class}: #{e.message}")
        end
      end

      # Looks for alternative stocks after the specialists have reported:
      # always when the user asked for them, and on an investment opinion
      # when the gate (Team::Gate) finds warning signs on a stock asked
      # about. Otherwise it passes the result through. It waits (a while)
      # for the startup refresh of the market store, so its screens see the
      # latest bars.
      class Scout < RobotLab::Robot
        # The most seconds to wait for the startup refresh.
        REFRESH_WAIT = 60

        attr_accessor :observer, :store_refresh, :gate

        # @param result [SimpleFlow::Result]
        # @return [SimpleFlow::Result] with the scout's report under its name
        def call(result)
          plan     = result.context[:plan] || Plan.everyone
          warnings = warnings(plan)
          return result unless plan.scout? || warnings.any?

          await_refresh
          Team.record(result, name, run(Team.scout_brief(plan, result, warnings), tools: :inherit))
        rescue StandardError => e
          result.with_context(name.to_sym, "#{name} failed: #{e.class}: #{e.message}")
        end

        # The gate's warning signs, on a plan that leaves alternatives to
        # them, said on the plan line either way.
        #
        # @param plan [Plan]
        # @return [Array<String>] none unless the plan is "consider"
        def warnings(plan)
          return [] unless plan.consider? && gate

          gate.reasons(plan.symbols).tap do |found|
            observer&.notice(found.empty? ? "no warning signs; no alternatives" : "scout steps in: #{found.join('; ')}")
          end
        end

        # Waits for a startup refresh still going, saying so on the plan line.
        #
        # @return [void]
        def await_refresh
          return unless store_refresh&.running?

          observer&.notice("scout is waiting for the market store refresh")
          store_refresh.wait(REFRESH_WAIT)
        end
      end

      # Writes the answer from the specialists' reports; streams it through
      # its on_content callback.
      class Writer < RobotLab::Robot
        attr_accessor :observer

        # @param result [SimpleFlow::Result]
        # @return [SimpleFlow::Result] whose value is the answer's RobotResult
        def call(result)
          Team.record(result, name, run(Team.writer_message(result)))
        end
      end
    end
  end
end
