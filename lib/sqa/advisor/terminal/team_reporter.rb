# frozen_string_literal: true

module SQA
  module Advisor
    module Terminal
      # Shows the team at work: the plan, then one line per tool call,
      # written whole when the call ends (specialists run in parallel, so a
      # line started before the call and finished after it would interleave).
      class TeamReporter < ToolReporter
        def initialize(out:, painter:)
          super
          @lock = Mutex.new
        end

        # @param plan [Team::Plan]
        def planned(plan) = notice(plan.to_s)

        # @param text [String] said on the plan line, e.g. that the planner failed
        def notice(text)
          say("  #{paint.call('▸', :cyan)} #{paint.call('plan', :bold)} #{paint.call('·', :blue)} #{text}")
        end

        # Runs the tool call, then writes its line.
        #
        # @param robot [String]
        # @param name [String] the tool's name
        # @param arguments [Hash]
        # @return [Object] the tool's result
        def tool_call(robot, name, arguments)
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          result  = yield
          say(line(robot, name, arguments, outcome(result, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)))
          result
        rescue StandardError => e
          say(line(robot, name, arguments, paint.call("✗ #{e.message}", :red)))
          raise
        end

        # @return [String] e.g. "  ⚙ technician · Risk Metrics · symbol=HL ✓ 0.4s"
        def line(robot, name, arguments, outcome)
          summary = args_summary(arguments)
          parts = ["  #{paint.call('⚙', :magenta)} #{paint.call(robot, :cyan)}", paint.call(label(name), :bold)]
          parts << summary unless summary.empty?
          "#{parts.join(" #{paint.call('·', :blue)} ")} #{outcome}"
        end

        # @return [String] ✓ with the time, or ✗ with the failure
        def outcome(result, elapsed)
          reason = error_message(result)
          reason ? paint.call("✗ #{reason}", :red) : paint.call(format("✓ %.1fs", elapsed), :green)
        end

        private

        def say(text) = @lock.synchronize { out.puts(text) }
      end
    end
  end
end
