# frozen_string_literal: true

module SQA
  module Advisor
    # Extended onto a team member's tool instances (after GuardedTool), so
    # each call is reported to the team's observer with the robot that made
    # it. Wraps #call, like GuardedTool, so argument validation still runs.
    module ReportedTool
      # @param tool [RubyLLM::Tool]
      # @param robot [String] the robot that owns the tool
      # @param observer [#tool_call, nil] nothing is wrapped without one
      # @return [RubyLLM::Tool]
      def self.wrap(tool, robot, observer)
        return tool unless observer

        tool.instance_variable_set(:@reported_robot, robot)
        tool.instance_variable_set(:@reported_observer, observer)
        tool.extend(self)
      end

      def call(tool_call: nil, **arguments)
        @reported_observer.tool_call(@reported_robot, name, arguments) { super }
      end
    end
  end
end
