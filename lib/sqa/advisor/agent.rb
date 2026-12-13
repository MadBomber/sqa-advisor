# frozen_string_literal: true

module SQA
  module Advisor
    class Agent
      TOOLS = [
        SQA::Advisor::Tools::StockPrice,
        SQA::Advisor::Tools::StockInfo,
        SQA::Advisor::Tools::IncomeStatement,
        SQA::Advisor::Tools::BalanceSheet,
        SQA::Advisor::Tools::CashFlow,
        SQA::Advisor::Tools::StockDividends,
        SQA::Advisor::Tools::StockRecommendations,
        SQA::Advisor::Tools::StockNewsSentiment,
        SQA::Advisor::Tools::StockTechnicalAnalysis,
        SQA::Advisor::Tools::StrategyLab,
        SQA::Advisor::Tools::RiskMetrics,
        SQA::Advisor::Tools::PriceChart,
        SQA::Advisor::Tools::PriceDashboard,
        SQA::Advisor::Tools::Indicator,
        SQA::Advisor::Tools::CurrencyConverter,
        SQA::Advisor::Tools::Calculator,
        SQA::Advisor::Tools::DateTool,
        SQA::Advisor::Tools::Wikipedia,
        SQA::Advisor::Tools::WebSearch
      ].freeze

      # @param mcp [McpServers] servers whose tools join the built-in ones;
      #   the caller owns them and closes them (McpServers#close)
      def initialize(model: ENV.fetch("SQA_ADVISOR_MODEL", "claude-sonnet-4-6"), mcp: McpServers.new([]))
        configure_ruby_llm
        @model         = model
        @mcp           = mcp
        @callbacks     = []
        @failure_guard = FailureGuard.new
        @chat          = build_chat
      end

      attr_reader :failure_guard, :mcp

      # Every user request starts with a fresh strategy-evaluation budget and failure count.
      def ask(input, &)
        SQA::Advisor::Tools::StrategyLab.budget.reset
        @failure_guard.reset
        full_input = "#{SQA::Advisor::Prompts::HUMAN_PREFIX}\n#{input}"
        @chat.ask(full_input, &)
      end

      def on_tool_call(&)
        register(:before_tool_call, &)
      end

      # Wraps each tool run: the block gets the ToolCall and a `run` block
      # returning the tool's result. Needs RubyLLM 2.x; on 1.x the block is
      # called before the tool with a `run` that returns nil.
      def around_tool_call(&block)
        return register(:around_tool_call, &block) if @chat.respond_to?(:around_tool_call)

        register(:before_tool_call) { |tool_call| block.call(tool_call) { nil } }
      end

      def reset
        @chat = build_chat
      end

      private

      # Callbacks are kept so #reset can re-attach them to the new chat.
      def register(hook, &block)
        @callbacks << [hook, block]
        @chat.public_send(hook, &block)
        self
      end

      def configure_ruby_llm
        RubyLLM.configure do |config|
          config.anthropic_api_key = ENV["ANTHROPIC_API_KEY"] if ENV["ANTHROPIC_API_KEY"]
          config.openai_api_key    = ENV["OPENAI_API_KEY"]    if ENV["OPENAI_API_KEY"]
        end
      end

      # Tool instances routed through the FailureGuard (see failure_guard.rb).
      # MCP tools count their failures against their server.
      def guarded_tools
        TOOLS.map { |klass| GuardedTool.wrap(klass.new, @failure_guard) } +
          @mcp.tools.map { |server, tool| GuardedTool.wrap(tool, @failure_guard, source: "#{server} (MCP)") }
      end

      def system_message
        timestamp = Time.now.utc.strftime("%A, %B %d, %Y %H:%M UTC")
        [SQA::Advisor::Prompts::SYSTEM_PROMPT, @mcp.instructions, "Today is #{timestamp}."].compact.join("\n\n")
      end

      def build_chat
        chat = RubyLLM.chat(model: @model)
                      .with_instructions(system_message)
                      .with_tools(*guarded_tools)

        @callbacks.each { |hook, cb| chat.public_send(hook, &cb) }

        chat
      end
    end
  end
end
