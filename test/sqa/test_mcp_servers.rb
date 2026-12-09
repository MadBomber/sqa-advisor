# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

class TestMcpServers < Minitest::Test
  Servers = SQA::Advisor::McpServers

  # A tool as a server would offer it: a RubyLLM tool with a prefixed name.
  class FakeTool < RubyLLM::Tool
    description "Fake MCP tool"
    param :action, desc: "What to do"

    def initialize(name, &reply)
      super()
      @name  = name
      @reply = reply || ->(action) { "did #{action}" }
    end

    attr_reader :name

    def execute(action:) = @reply.call(action)
  end

  # Stands in for a RubyLLM::MCP connection.
  class FakeMcp
    attr_reader :closed

    def initialize(tools: [], error: nil)
      @tools = tools
      @error = error
    end

    def tools
      raise @error if @error

      @tools
    end

    def close = @closed = true
  end

  CONFIG = <<~YAML
    peekaboo:
      command: [peekaboo, mcp, serve, --allow-foreground]
      timeout: 120
      env: { LOG: "1" }
      note: Chrome automation
    docs:
      url: https://example.test/mcp
  YAML

  # Agent#initialize configures RubyLLM from ENV; a chat needs a key, never a request.
  def with_api_key
    saved = ENV.fetch("ANTHROPIC_API_KEY", nil)
    ENV["ANTHROPIC_API_KEY"] = "test-key"
    yield
  ensure
    ENV["ANTHROPIC_API_KEY"] = saved
  end

  def server(name, mcp, note: nil) = Servers::Server.new(name:, mcp:, note:)

  # --- config ----------------------------------------------------------------

  def test_config_path_prefers_the_env_override_then_xdg_then_home
    assert_equal "/x/mcp.yml", Servers.config_path({ "SQA_ADVISOR_MCP_CONFIG" => "/x/mcp.yml" })
    assert_equal "/xdg/sqa-advisor/mcp.yml", Servers.config_path({ "XDG_CONFIG_HOME" => "/xdg", "HOME" => "/h" })
    assert_equal "/h/.config/sqa-advisor/mcp.yml", Servers.config_path({ "HOME" => "/h" })
  end

  def test_parse_reads_servers_and_rejects_bad_entries
    assert_equal %w[peekaboo docs], Servers.parse(CONFIG).keys

    assert_raises(ArgumentError) { Servers.parse("- a list\n") }
    assert_match(/unknown settings args/, assert_raises(ArgumentError) { Servers.parse("x:\n  command: a\n  args: b\n") }.message)
    assert_match(/either command or url/, assert_raises(ArgumentError) { Servers.parse("x:\n  timeout: 5\n") }.message)
    assert_match(/either command or url/, assert_raises(ArgumentError) { Servers.parse("x:\n  command: a\n  url: b\n") }.message)
  end

  def test_connection_builds_rubyllm_mcp_keywords
    config = Servers.parse(CONFIG)

    assert_equal({ name: "peekaboo", prefix: "peekaboo", env: { "LOG" => "1" }, timeout: 120,
                   command: %w[peekaboo mcp serve --allow-foreground] },
                 Servers.connection("peekaboo", config["peekaboo"]))
    assert_equal({ name: "docs", prefix: "docs", env: {}, url: "https://example.test/mcp" },
                 Servers.connection("docs", config["docs"]))
  end

  def test_load_connects_each_configured_server
    Dir.mktmpdir do |dir|
      path = File.join(dir, "mcp.yml")
      File.write(path, CONFIG)
      seen    = []
      servers = Servers.load(path, connect: ->(**kw) { seen << kw[:name] and FakeMcp.new })

      assert_equal %w[peekaboo docs], seen
      assert_equal "Chrome automation", servers.servers.first.note
    end
  end

  def test_a_missing_config_means_no_servers
    refute Servers.load(nil).any?
    refute Servers.load("/no/such/mcp.yml").any?
  end

  # --- tools -------------------------------------------------------------------

  def test_tools_skip_a_server_that_fails_to_start
    good    = FakeMcp.new(tools: [FakeTool.new("peekaboo_see"), FakeTool.new("peekaboo_click")])
    servers = Servers.new([server("peekaboo", good, note: "screen"),
                           server("broken", FakeMcp.new(error: RuntimeError.new("no such command")))])

    assert_equal(%w[peekaboo_see peekaboo_click], servers.tools.map { it.last.name })
    assert_equal({ "peekaboo" => 2 }, servers.summary)
    assert_equal({ "broken" => "no such command" }, servers.errors)
    assert_match(/- peekaboo \(tools named peekaboo_\*\): screen/, servers.instructions)
    refute_match(/broken/, servers.instructions)
  end

  def test_close_stops_every_server
    mcps = [FakeMcp.new, FakeMcp.new]
    Servers.new(mcps.each_with_index.map { |mcp, i| server("s#{i}", mcp) }).close

    assert(mcps.all?(&:closed))
  end

  # --- agent and guard -----------------------------------------------------------

  def test_agent_offers_mcp_tools_and_names_the_servers_in_its_instructions
    servers = Servers.new([server("peekaboo", FakeMcp.new(tools: [FakeTool.new("peekaboo_see")]), note: "screen")])
    agent   = with_api_key { SQA::Advisor::Agent.new(model: "claude-sonnet-4-6", mcp: servers) }
    chat    = agent.instance_variable_get(:@chat)

    assert_includes chat.tools.keys.map(&:to_s), "peekaboo_see"
    assert_equal SQA::Advisor::Agent::TOOLS.size + 1, chat.tools.size
    assert_match(/peekaboo \(tools named peekaboo_\*\): screen/, chat.messages.first.content.to_s)
  end

  def test_mcp_tool_failures_count_against_their_server
    guard = SQA::Advisor::FailureGuard.new(limit: 1)
    tool  = SQA::Advisor::GuardedTool.wrap(FakeTool.new("peekaboo_see") { |_| { error: "Screen Recording permission denied" } },
                                           guard, source: "peekaboo (MCP)")
    tool.call(action: "screen")

    assert_equal 1, guard.failures("peekaboo (MCP)")
    assert_match(/peekaboo \(MCP\) calls have already failed/, tool.call(action: "window"))
  end

  # --- CLI -----------------------------------------------------------------------

  def test_cli_names_started_servers_in_the_banner_and_reports_failures
    out     = StringIO.new
    cli     = SQA::Advisor::CLI.new(["--no-color"], out:, err: StringIO.new, env: {})
    servers = Servers.new([server("peekaboo", FakeMcp.new(tools: [FakeTool.new("peekaboo_see")])),
                           server("broken", FakeMcp.new(error: RuntimeError.new("boom")))])
    cli.instance_variable_set(:@mcp, cli.start_mcp(loader: ->(_path) { servers }))

    assert_match(/MCP server broken did not start: boom/, out.string)
    assert_match(/MCP: peekaboo \(1 tools\)/, cli.banner)
  end

  def test_cli_no_mcp_clears_the_config_path
    assert_nil SQA::Advisor::CLI.new(["--no-mcp"], out: StringIO.new, err: StringIO.new, env: {}).options[:mcp_config]
    assert_equal "/x.yml",
                 SQA::Advisor::CLI.new(["--mcp-config", "/x.yml"], out: StringIO.new, err: StringIO.new, env: {})
                                  .options[:mcp_config]
  end
end
