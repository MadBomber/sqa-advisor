# frozen_string_literal: true

require "test_helper"
require "stringio"

class TestMcpServer < Minitest::Test
  Server = SQA::Advisor::McpServer

  # A tool double: a namespaced name, a schema, and a block for #call.
  class FakeTool
    attr_reader :description, :parameters_schema

    def initialize(name, schema: { "type" => "object", "properties" => {} }, &block)
      @name              = name
      @description       = "does #{name}"
      @parameters_schema = schema
      @block             = block || ->(**) { "ok" }
    end

    def name = "sqa--advisor--tools--#{@name}"

    def call(**) = @block.call(**)
  end

  def server(*tools) = Server.new(tools: tools.empty? ? [FakeTool.new("echo") { |**args| JSON.generate(args) }] : tools)

  def request(id, method, params = nil) = { jsonrpc: "2.0", id:, method:, params: }.compact

  def test_initialize_answers_with_the_clients_protocol_when_supported
    result = server.handle(request(1, "initialize", { protocolVersion: "2025-06-18" }))[:result]

    assert_equal "2025-06-18", result[:protocolVersion]
    assert_equal({ tools: {} }, result[:capabilities])
    assert_equal "sqa-advisor", result.dig(:serverInfo, :name)
    assert_equal Server::PROTOCOLS.first,
                 server.handle(request(1, "initialize", { protocolVersion: "1999-01-01" })).dig(:result, :protocolVersion)
  end

  def test_notifications_and_blank_lines_get_no_answer
    assert_nil server.handle({ jsonrpc: "2.0", method: "notifications/initialized" })
    assert_nil server.handle_line("  \n")
  end

  def test_bad_messages_get_json_rpc_errors
    assert_equal Server::PARSE_ERROR, server.handle_line("{nope").dig(:error, :code)
    assert_equal Server::INVALID_REQUEST, server.handle([1, 2]).dig(:error, :code)
    missing = server.handle(request(7, "resources/list"))

    assert_equal 7, missing[:id]
    assert_equal Server::METHOD_NOT_FOUND, missing.dig(:error, :code)
    assert_equal({}, server.handle(request(8, "ping"))[:result])
  end

  def test_tools_list_serves_names_without_the_namespace
    schema = { "type" => "object", "properties" => { "symbol" => { "type" => "string" } }, "required" => ["symbol"] }
    tools  = server(FakeTool.new("fair_value", schema:), FakeTool.new("ping_me", schema: nil))
             .handle(request(2, "tools/list")).dig(:result, :tools)

    assert_equal(%w[fair_value ping_me], tools.map { it[:name] })
    assert_equal schema, tools.first[:inputSchema]
    assert_equal "does fair_value", tools.first[:description]
    assert_equal({ type: "object", properties: {} }, tools.last[:inputSchema])
  end

  def test_tools_call_passes_symbol_keyword_arguments
    result = server.handle(request(3, "tools/call", { name: "echo", arguments: { symbol: "HL" } }))[:result]

    assert_equal [{ type: "text", text: '{"symbol":"HL"}' }], result[:content]
    refute result[:isError]
  end

  def test_tool_failures_are_results_marked_as_errors
    failing = FakeTool.new("broken") { |**| "Error fetching HL: HTTP 429" }
    raising = FakeTool.new("raises") { |**| raise IOError, "pipe closed" }
    srv     = server(failing, raising)

    assert srv.handle(request(4, "tools/call", { name: "broken" })).dig(:result, :isError)
    raised = srv.handle(request(5, "tools/call", { name: "raises", arguments: {} }))[:result]

    assert raised[:isError]
    assert_equal "Error: IOError: pipe closed", raised[:content].first[:text]
  end

  def test_unknown_tool_is_an_invalid_params_error
    reply = server.handle(request(6, "tools/call", { name: "nope" }))

    assert_equal Server::INVALID_PARAMS, reply.dig(:error, :code)
    assert_match(/Unknown tool: nope/, reply.dig(:error, :message))
  end

  def test_tool_result_marks_hash_errors_and_encodes_hashes
    result = Server.tool_result({ error: "Invalid tool arguments: missing symbol" })

    assert result[:isError]
    assert_equal '{"error":"Invalid tool arguments: missing symbol"}', result[:content].first[:text]
    refute Server.tool_result('{"symbol":"HL"}')[:isError]
  end

  def test_run_answers_each_request_on_its_own_line
    input  = StringIO.new([request(1, "ping"), { jsonrpc: "2.0", method: "notifications/initialized" },
                           request(2, "tools/list")].map { JSON.generate(it) }.join("\n"))
    output = StringIO.new

    assert_equal 0, Server.new(tools: [FakeTool.new("echo")], input:, output:).run
    replies = output.string.lines.map { JSON.parse(it) }

    assert_equal([1, 2], replies.map { it["id"] })
  end

  def test_serve_sets_the_options_then_runs_the_server
    server = Struct.new(:ran) { def run = (self.ran = true) && 0 }.new

    assert_equal 0, Server.serve({ debug: false, open: true, fast_model: "haiku", fast_provider: "anthropic" },
                                 build: -> { server })
    assert server.ran
    assert SQA::Advisor::Tools::PriceDashboard.opener
    assert_equal "anthropic/haiku", SQA::Advisor::Helpers.model.to_s
  ensure
    SQA::Advisor::Tools::PriceDashboard.open_in_browser(false)
    SQA::Advisor::Helpers.model = nil
  end

  def test_default_tools_are_the_teams_tools_behind_one_guard
    guard = SQA::Advisor::FailureGuard.new
    tools = Server.default_tools(guard)

    assert_equal SQA::Advisor::Team::TOOLS.size, tools.size
    assert tools.all?(SQA::Advisor::GuardedTool)
    assert_includes tools.map { Server.tool_name(it) }, "fair_value"
  end
end
