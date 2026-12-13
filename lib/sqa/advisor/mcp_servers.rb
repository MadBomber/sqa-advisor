# frozen_string_literal: true

require "yaml"

module SQA
  module Advisor
    # The MCP servers whose tools the agent may use, from a YAML file such as
    # ~/.config/sqa-advisor/mcp.yml:
    #
    #   peekaboo:
    #     command: [peekaboo, mcp, serve, --allow-foreground]
    #     timeout: 120
    #     note: macOS screen and Chrome automation; reads sites the user is logged in to
    #
    # Each entry names a server and gives either `command` (a stdio server)
    # or `url` (Streamable HTTP), plus optional `env`, `timeout` and `note`.
    # A server's tools are offered as `<name>_<tool>`. RubyLLM's built-in
    # MCP client does the talking (RubyLLM.mcp, ruby_llm >= 2.2.3).
    class McpServers
      CONFIG_ENV   = "SQA_ADVISOR_MCP_CONFIG"
      SETTINGS     = %w[command url env timeout note].freeze
      DEFAULT_PATH = File.join("sqa-advisor", "mcp.yml")

      # One configured server: its RubyLLM::MCP connection and what it offers.
      Server = Data.define(:name, :mcp, :note) do
        # Starts the server if needed and lists its tools.
        #
        # @return [Array(Array<Array(String, RubyLLM::MCP::Tool)>, String)] the
        #   [name, tool] pairs and nil, or no pairs and why the server failed
        def listing
          [mcp.tools.map { [name, it] }, nil]
        rescue StandardError => e
          [[], e.message]
        end

        # @return [String] how the system prompt describes this server
        def prompt_line = "- #{name} (tools named #{name}_*)#{": #{note}" if note}"
      end

      # @param env [#[]] for CONFIG_ENV, XDG_CONFIG_HOME and HOME
      # @return [String] the config file to read
      def self.config_path(env = ENV)
        return env[CONFIG_ENV] if env[CONFIG_ENV].to_s.strip != ""

        base = env["XDG_CONFIG_HOME"].to_s.strip
        base = File.join(env.fetch("HOME", Dir.home), ".config") if base.empty?
        File.join(base, DEFAULT_PATH)
      end

      # @param text [String] the YAML config
      # @return [Hash{String => Hash}] settings by server name
      # @raise [ArgumentError] when an entry is malformed
      def self.parse(text)
        config = YAML.safe_load(text) || {}
        raise ArgumentError, "MCP config must map server names to settings" unless config.is_a?(Hash)

        config.each { |name, settings| check(name, settings) }
      end

      # @raise [ArgumentError] when `settings` is not a usable server entry
      def self.check(name, settings)
        raise ArgumentError, "MCP server '#{name}': settings must be a mapping" unless settings.is_a?(Hash)

        unknown = settings.keys - SETTINGS
        raise ArgumentError, "MCP server '#{name}': unknown settings #{unknown.join(', ')}" if unknown.any?
        return if settings.key?("command") ^ settings.key?("url")

        raise ArgumentError, "MCP server '#{name}': give either command or url"
      end

      # Keywords for RubyLLM.mcp from one config entry.
      #
      # @return [Hash]
      def self.connection(name, settings)
        target = settings["url"] ? { url: settings["url"] } : { command: Array(settings["command"]).map(&:to_s) }
        { name: name.to_s, prefix: name.to_s, env: settings.fetch("env", {}).transform_keys(&:to_s),
          timeout: settings["timeout"], **target }.compact
      end

      # @param path [String, nil] nil or a missing file means no servers
      # @param connect [#call] builds a connection from RubyLLM.mcp keywords
      # @return [McpServers]
      def self.load(path, connect: RubyLLM.method(:mcp))
        return new([]) unless path && File.file?(path)

        servers = parse(File.read(path)).map do |name, settings|
          Server.new(name:, mcp: connect.call(**connection(name, settings)), note: settings["note"])
        end
        new(servers)
      end

      attr_reader :servers, :errors

      def initialize(servers)
        @servers = servers
        @errors  = {}
        @tools   = nil
      end

      def any? = servers.any?

      # Every reachable server's tools, as [server name, tool] pairs. Starts
      # each server on first use; a server that fails to start is left out
      # and its error kept in #errors.
      #
      # @return [Array<Array(String, RubyLLM::MCP::Tool)>]
      def tools
        @tools ||= servers.flat_map do |server|
          pairs, error = server.listing
          @errors[server.name] = error if error
          pairs
        end
      end

      # @return [Hash{String => Integer}] tool count by server that started
      def summary
        tools.map(&:first).tally
      end

      # Lines for the system prompt describing each started server.
      #
      # @return [String, nil]
      def instructions
        started = summary
        lines   = servers.filter_map { |server| server.prompt_line if started.key?(server.name) }
        return nil if lines.empty?

        "**MCP servers** -- extra tools from servers the user connected:\n#{lines.join("\n")}"
      end

      # @return [String, nil] e.g. "MCP: peekaboo (27 tools)", or nil with none started
      def banner_line = self.class.banner_line(summary)

      # @param summary [Hash{String => Integer}] tool count by server
      # @return [String, nil]
      def self.banner_line(summary)
        return nil if summary.empty?

        "MCP: #{summary.map { |name, count| "#{name} (#{count} tools)" }.join(', ')}"
      end

      # Stops every server's process or session.
      def close
        servers.each { |server| server.mcp.close }
      end
    end
  end
end
