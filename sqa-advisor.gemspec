# frozen_string_literal: true

require_relative "lib/sqa/advisor/version"

Gem::Specification.new do |spec|
  spec.name     = "sqa-advisor"
  spec.version  = SQA::Advisor::VERSION
  spec.authors  = ["Dewayne VanHoozer"]
  spec.email    = ["dvanhoozer@gmail.com"]

  spec.summary     = "AI-powered investment advisor built on SQA"
  spec.description = "Extends the SQA technical analysis library with LLM-powered investment " \
                     "reports, fundamental data (income statement, balance sheet, cash flow), " \
                     "news sentiment, currency conversion, and conversational stock analysis."
  spec.homepage    = "https://github.com/MadBomber/sqa-advisor"
  spec.license     = "MIT"
  spec.required_ruby_version = ">= 4.0"

  spec.files         = Dir.glob("{bin,lib,test}/**/*") + %w[.env.example Gemfile sqa-advisor.gemspec]
  spec.executables   = ["sqa-advisor"]
  spec.require_paths = ["lib"]

  spec.add_dependency "dotenv",    "~> 3.0"
  spec.add_dependency "httparty",  "~> 0.22"
  spec.add_dependency "logger"
  spec.add_dependency "myway_config"  # XDG-aware configuration management (extends anyway_config)
  spec.add_dependency "ostruct"
  spec.add_dependency "readline"
  spec.add_dependency "robot_lab", ">= 0.6.4" # the advisor team: robots, network, prompt templates
  spec.add_dependency "ruby_llm", ">= 2.2.3", "< 2.3" # built-in MCP client (RubyLLM.mcp)
  spec.add_dependency "ruby_llm-providers-claude_code", ">= 0.0.1" # registers the claude_code provider
  spec.add_dependency "sqa", ">= 0.0.41" # SQA::Refresh (startup refresh) and SQA::Correlation (scout)
  spec.add_dependency "sqa-chart", ">= 0.3.0" # PriceChart tool: Vega-Lite via vl-convert, imgcat display, indicators
  spec.add_dependency "sqa-cb", ">= 0.0.1" # CrystalBall tool: historical replay projection, backtest, odds
  spec.add_dependency "sqa-fv", ">= 0.0.1" # FairValue tool: valuation models over SEC EDGAR statements

  spec.add_development_dependency "debug_me"
  spec.add_development_dependency "flay"
  spec.add_development_dependency "flog"
  spec.add_development_dependency "minitest", "~> 6.0" # 6.x ships the `minitest` executable asgard test runs
  spec.add_development_dependency "minitest-mock" # Object#stub, split out of minitest in 5.27
  spec.add_development_dependency "racc" # flog/flay transitively need this on Ruby 4+
  spec.add_development_dependency "reek" # code smell gate (asgard reek_check)
  spec.add_development_dependency "rubocop"
  spec.add_development_dependency "simplecov"
  spec.metadata["rubygems_mfa_required"] = "true"
end
