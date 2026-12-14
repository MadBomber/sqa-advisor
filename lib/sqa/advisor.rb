# frozen_string_literal: true

require "ruby_llm"
require "dotenv/load"
require "httparty"
require "json"
require "uri"
require "date"
require "sqa"
require "sqa/chart"

require_relative "advisor/version"
require_relative "advisor/prompts"
require_relative "advisor/tool_dsl"
require_relative "advisor/tools/json_reply"
require_relative "advisor/tools/yahoo_finance"
require_relative "advisor/tools/price_history"
require_relative "advisor/tools/chart_files"
require_relative "advisor/tools/fmp_fallback"
require_relative "advisor/price_stats"
require_relative "advisor/risk_stats"

Dir[File.join(__dir__, "advisor", "tools", "*.rb")].each { |f| require f }

require_relative "advisor/failure_guard"
require_relative "advisor/mcp_servers"
require_relative "advisor/preloader"
require_relative "advisor/agent"
require_relative "advisor/terminal"
require_relative "advisor/cli"
