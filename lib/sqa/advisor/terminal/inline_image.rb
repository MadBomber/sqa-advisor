# frozen_string_literal: true

module SQA
  module Advisor
    module Terminal
      # Shows images inside the terminal with iTerm2's imgcat (via sqa-chart's
      # Terminal). Only offered when the output is an iTerm2 TTY; elsewhere
      # the Markdown image line is printed as text.
      module InlineImage
        WIDTH = "90%"

        module_function

        # @param out [IO]
        # @param env [#[]]
        # @return [Boolean]
        def supported?(out, env = ENV)
          out.respond_to?(:tty?) && out.tty? &&
            (env["TERM_PROGRAM"] == "iTerm.app" || env["LC_TERMINAL"] == "iTerm2")
        end

        # @param out [IO]
        # @param env [#[]]
        # @return [#call, nil] path => true when shown; nil when unsupported
        def for(out, env = ENV)
          return nil unless supported?(out, env)

          terminal = SQA::Chart::Terminal.new(width: WIDTH)
          ->(path) { terminal.show(path) }
        end
      end
    end
  end
end
