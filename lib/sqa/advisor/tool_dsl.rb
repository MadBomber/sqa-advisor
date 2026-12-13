# frozen_string_literal: true

# RubyLLM 2.x renamed the tool DSL: `param name, desc:` became
# `parameter name, description:`. The advisor's tools are written against the
# 1.x spelling, and which RubyLLM gets loaded depends on the bundle mode (the
# local `sqa` checkout requires RubyLLM >= 2.0; released gems may resolve 1.x).
# This keeps one set of tool definitions loadable under both.
unless RubyLLM::Tool.respond_to?(:param)
  module SQA
    module Advisor
      # Adds the RubyLLM 1.x `param` macro on top of the 2.x `parameter` macro.
      module ToolDsl
        def param(name, desc: nil, **)
          parameter(name, description: desc, **)
        end
      end
    end
  end

  RubyLLM::Tool.extend(SQA::Advisor::ToolDsl)
end
