# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    # Serves the advisor's tools over the Model Context Protocol (stdio
    # transport: one JSON-RPC 2.0 message per line), so an agent that cannot
    # take RubyLLM tools -- the Claude Code CLI behind the claude_code
    # provider -- can still call them. `sqa-advisor --mcp-server` runs it.
    #
    # Only what a tool server needs: initialize, ping, tools/list and
    # tools/call. Each call goes through the tools' FailureGuard, so the
    # retry and per-source limits hold here too; a server process lives for
    # one Claude Code turn, which makes it one "request" for the guard.
    class McpServer
      NAME             = "sqa-advisor"
      PROTOCOLS        = %w[2025-11-25 2025-06-18 2025-03-26 2024-11-05].freeze
      PARSE_ERROR      = -32_700
      INVALID_REQUEST  = -32_600
      METHOD_NOT_FOUND = -32_601
      INVALID_PARAMS   = -32_602

      # A JSON-RPC error answer.
      class RpcError < StandardError
        attr_reader :code

        def initialize(code, message)
          super(message)
          @code = code
        end
      end

      # The advisor's tools, each routed through one FailureGuard.
      #
      # @param guard [FailureGuard]
      # @return [Array<RubyLLM::Tool>]
      def self.default_tools(guard = FailureGuard.new)
        Team::TOOLS.map { |klass| GuardedTool.wrap(klass.new, guard) }
      end

      # The name a tool is served under: RubyLLM's name without its
      # namespace ("sqa--advisor--tools--fair_value" => "fair_value").
      #
      # @param tool [RubyLLM::Tool]
      # @return [String]
      def self.tool_name(tool) = tool.name.to_s.split("--").last

      # `sqa-advisor --mcp-server`: serves the tools on stdin/stdout until the
      # client disconnects.
      #
      # @param options [Hash] the CLI's :debug, :open and model options (ModelSpec.options)
      # @param build [#call] returns the server to run; injectable for tests
      # @return [Integer] exit status
      def self.serve(options, build: -> { stdio })
        $DEBUG_ME = options[:debug] # its log goes to stderr here, never out with the protocol
        Tools::PriceDashboard.open_in_browser(options[:open])
        Helpers.model = ModelSpec.of(options, :fast_model)
        build.call.run
      end

      # Runs a server on this process's stdin and stdout. Everything else
      # the process prints (sqa's debug_me log, warnings, subprocesses) is
      # sent to stderr, so only protocol messages reach stdout.
      #
      # @return [McpServer]
      def self.stdio(tools: default_tools, input: $stdin)
        protocol = $stdout.dup
        protocol.sync = true
        $stdout.reopen($stderr)
        new(tools: tools, input: input, output: protocol)
      end

      # @param tools [Array<RubyLLM::Tool>]
      # @param input [IO] where requests arrive
      # @param output [IO] where answers go
      def initialize(tools:, input: $stdin, output: $stdout)
        @tools  = tools.to_h { [self.class.tool_name(it), it] }
        @input  = input
        @output = output
      end

      # Answers requests until the input closes.
      #
      # @return [Integer] exit status 0
      def run
        @input.each_line do |line|
          reply = handle_line(line)
          @output.puts(JSON.generate(reply)) if reply
        end
        0
      end

      # @param line [String] one JSON-RPC message
      # @return [Hash, nil] the answer, or nil for a notification or a blank line
      def handle_line(line)
        return nil if line.strip.empty?

        handle(JSON.parse(line, symbolize_names: true))
      rescue JSON::ParserError => e
        error_reply(nil, PARSE_ERROR, "Parse error: #{e.message}")
      end

      # @param message [Hash] a parsed JSON-RPC request or notification, symbol keys
      # @return [Hash, nil] the answer; nil for a notification
      def handle(message)
        case message
        in { id: } then answer(id, message[:method], message[:params] || {})
        in Hash then nil
        else error_reply(nil, INVALID_REQUEST, "Invalid request")
        end
      end

      # @return [Hash] the JSON-RPC answer to one request
      def answer(id, method, params)
        { jsonrpc: "2.0", id: id, result: dispatch(method, params) }
      rescue RpcError => e
        error_reply(id, e.code, e.message)
      end

      # @return [Hash] the method's result
      # @raise [RpcError] for a method this server does not offer
      def dispatch(method, params)
        case method
        when "initialize" then initialize_result(params)
        when "ping" then {}
        when "tools/list" then { tools: @tools.map { |name, tool| listing(name, tool) } }
        when "tools/call" then call_tool(params)
        else raise RpcError.new(METHOD_NOT_FOUND, "Method not found: #{method}")
        end
      end

      # @param params [Hash] the client's initialize params, symbol keys
      # @return [Hash] the protocol version (the client's when supported), capabilities and server info
      def initialize_result(params)
        asked = params[:protocolVersion]
        { protocolVersion: PROTOCOLS.include?(asked) ? asked : PROTOCOLS.first,
          capabilities: { tools: {} }, serverInfo: { name: NAME, version: VERSION } }
      end

      # @return [Hash] a tools/list entry
      def listing(name, tool)
        { name: name, description: tool.description.to_s, inputSchema: input_schema(tool) }
      end

      # @return [Hash] the tool's JSON Schema; an empty object schema when it takes nothing
      def input_schema(tool)
        schema = tool.parameters_schema
        schema.is_a?(Hash) ? schema : { type: "object", properties: {} }
      end

      # Runs one tool. A tool's own failure ("Error ...", "Refused: ...") is a
      # result marked isError, not a protocol error, so the agent reads it.
      #
      # @param params [Hash] name and arguments
      # @return [Hash] MCP tool result: text content and isError
      # @raise [RpcError] for a tool this server does not have
      def call_tool(params)
        tool = @tools.fetch(params[:name].to_s) do
          raise RpcError.new(INVALID_PARAMS, "Unknown tool: #{params[:name]}")
        end
        self.class.tool_result(run_tool(tool, params[:arguments] || {}))
      end

      # @param result [String, Hash] what the tool returned
      # @return [Hash] MCP content with isError set from FailureGuard.error_text
      def self.tool_result(result)
        text = result.is_a?(String) ? result : JSON.generate(result)
        { content: [{ type: "text", text: text }], isError: !FailureGuard.error_text(result).nil? }
      end

      private

      def run_tool(tool, arguments)
        tool.call(**arguments.transform_keys(&:to_sym))
      rescue StandardError => e
        "Error: #{e.class}: #{e.message}"
      end

      def error_reply(id, code, message)
        { jsonrpc: "2.0", id: id, error: { code: code, message: message } }
      end
    end
  end
end
