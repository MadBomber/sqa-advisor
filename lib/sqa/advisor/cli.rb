# frozen_string_literal: true

require "optparse"
require "readline"
require "stringio"

module SQA
  module Advisor
    # The interactive `sqa-advisor` REPL. bin/sqa-advisor only calls #run.
    class CLI
      EXIT_WORDS = %w[exit quit bye].freeze

      attr_reader :options

      def initialize(argv = ARGV, out: $stdout, err: $stderr, env: ENV)
        @out     = out
        @err     = err
        @env     = env
        @options = parse_options(argv.dup)
        @paint   = Terminal::Painter.new(enabled: options[:color])
        @agent = @stream = @mcp = nil
        @refresh = StoreRefresh.for(options, env)
      end

      def parse_options(argv)
        opts   = { model: @env["SQA_ADVISOR_MODEL"], fast_model: @env["SQA_ADVISOR_FAST_MODEL"], debug: false,
                   preload_mode: :update, color: color_terminal?, open: false, refresh: true,
                   skills: Team::Skills.enabled?(@env),
                   mcp_config: McpServers.config_path(@env), provider: @env["SQA_ADVISOR_PROVIDER"] }
        parser = option_parser(opts)
        parser.parse!(argv)
        opts.merge(ModelSpec.options(opts), help: parser.to_s, args: argv)
      end

      # A declarative list of switches, all writing into the options hash.
      # :reek:FeatureEnvy :reek:TooManyStatements
      def option_parser(opts)
        parser = OptionParser.new("Usage: sqa-advisor [options]\n       sqa-advisor --preload SYMBOLS|FILE ...")
        parser.on("-m", "--model [PROVIDER/]MODEL", "The team's model, e.g. anthropic/claude-sonnet-4-6 " \
                                                    "(default: robot_lab's configured model)") { |model| opts[:model] = model }
        parser.on("--fast-model [PROVIDER/]MODEL", "The planner's and tool helpers' model (default: --model)") do |model|
          opts[:fast_model] = model
        end
        parser.on("--provider NAME", "Provider for a model given without a PROVIDER/ prefix") { opts[:provider] = it }
        parser.on("-d", "--debug", "Show sqa's internal API error log") { opts[:debug] = true }
        parser.on("-p", "--preload", "Store daily bars for the symbols (or files of symbols) given, then exit") do
          opts[:action] = :preload
        end
        parser.on("--refetch", "With --preload: download whole histories again, keeping them only if longer") do
          opts[:preload_mode] = :refetch
        end
        parser.on("--[no-]refresh", "Bring every stored stock's daily bars up to date in the background " \
                                    "at startup (default: on; needs Alpaca's keys)") { |on| opts[:refresh] = on }
        parser.on("--mcp-config PATH", "MCP servers file (default: #{opts[:mcp_config]})") { |path| opts[:mcp_config] = path }
        parser.on("--no-mcp", "Start no MCP servers") { opts[:mcp_config] = nil }
        parser.on("--mcp-server", "Serve the advisor's tools over MCP on stdio (used by --provider claude_code)") do
          opts[:action] = :mcp_server
        end
        parser.on("--[no-]skills", "Give the robots their analyst skills (default: on; SQA_ADVISOR_SKILLS=off)") do |on|
          opts[:skills] = on
        end
        parser.on("-o", "--open", "Open each PriceDashboard page in the browser as it is written") { opts[:open] = true }
        parser.on("--[no-]color", "Force color on or off") { |color| opts[:color] = color }
        parser.on("-v", "--version", "Print the version") { opts[:action] = :version }
        parser.on("-h", "--help", "Show this help") { opts[:action] = :help }
        parser
      end

      # @return [Integer] process exit status
      def run
        case options[:action]
        when :help    then say(options[:help])
        when :version then say("sqa-advisor #{VERSION}")
        when :preload then preload(Preloader.symbols(options[:args]))
        when :mcp_server then McpServer.serve(options)
        else start_session
        end
      end

      # Stores daily bars for each symbol, one status line per symbol.
      #
      # @param symbols [Array<String>]
      # @param preloader [Preloader] injectable for tests
      # @return [Integer] 0 when every symbol has bars stored, else 1
      def preload(symbols, preloader: Preloader.new(mode: options[:preload_mode]))
        return usage_error("--preload needs symbols or a file of symbols") if symbols.empty?

        $DEBUG_ME = options[:debug] # sqa logs each API error unless this is off
        results   = quietly { preloader.run(symbols) { say(@paint.call(it.line, it.ok? ? :green : :red)) } }
        results.all?(&:ok?) ? 0 : 1
      end

      # @return [Integer] exit status 2
      def usage_error(message)
        @err.puts(message, options[:help])
        2
      end

      # Shows the models the team's robots resolved to (provider/model, as
      # RubyLLM routed them); before the team exists, the models as given.
      def banner
        main, fast = @agent&.models || [ModelSpec.of(options, :model).label, ModelSpec.of(options, :fast_model).label]
        box([["SQA Advisor  ·  AI Investment Analyst", :bold, :white],
             ["Model: #{main}  ·  fast: #{fast}"],
             ["Team: planner → #{Team.specialist_names.join(', ')} → scout → writer"],
             ["Skills: #{options[:skills] ? "on (#{Team::Skills.names.size})" : 'off'}"],
             ["Market store: #{@refresh.state}"],
             *[@mcp&.banner_line].compact.map { [it] },
             ["Commands: reset · exit   (Ctrl+C stops an answer, Ctrl+D quits)", :dim]])
      end

      # @param rows [Array<Array>] each row: text, then its styles
      def box(rows)
        width = rows.map { |text, *| text.size }.max + 2
        edge  = @paint.call("│", :cyan)
        body  = rows.map { |text, *styles| "#{edge} #{@paint.call(text.ljust(width - 1), *styles)}#{edge}" }
        rule  = "─" * width
        [@paint.call("╭#{rule}╮", :cyan), *body, @paint.call("╰#{rule}╯", :cyan)].join("\n")
      end

      # @return [:exit, :reset, nil]
      def command_for(input)
        word = input.strip.downcase
        return :exit if EXIT_WORDS.include?(word)

        :reset if word == "reset"
      end

      def prompt
        @paint.call("You ▸ ", :bold, :green)
      end

      # Starts the configured MCP servers (listing their tools) before the
      # banner, so it can name them. A server that fails is reported and skipped.
      #
      # @param loader [#call] path -> McpServers; injectable for tests
      # @return [McpServers]
      def start_mcp(loader: McpServers.method(:load))
        mcp = loader.call(options[:mcp_config])
        quietly { mcp.tools }
        mcp.errors.each { |name, error| notice("MCP server #{name} did not start: #{error}", :yellow) }
        mcp
      end

      private

      def say(text)
        @out.puts(text)
        0
      end

      def color_terminal?
        @out.respond_to?(:tty?) && @out.tty? && !@env.key?("NO_COLOR")
      end

      def start_session
        @mcp = start_mcp
        @agent = build_agent
        @refresh.start
        greet
        repl
      rescue StandardError => e
        @err.puts(@paint.call("Failed to start SQA Advisor: #{e.message}", :red))
        1
      ensure
        [@refresh, @mcp].compact.each(&:close)
      end

      def greet
        $DEBUG_ME = options[:debug] # sqa turns debug_me on when it loads
        @out.puts(banner, "")
      end

      def build_agent
        Tools::PriceDashboard.open_in_browser(options[:open])
        team = Team.new(model: ModelSpec.of(options, :model), fast: ModelSpec.of(options, :fast_model),
                        mcp: @mcp || McpServers.new([]), skills: options[:skills], store_refresh: @refresh,
                        observer: Terminal::TeamReporter.new(out: @out, painter: @paint))
        RubyLLM.logger.level = options[:debug] ? Logger::DEBUG : Logger::WARN # robot_lab's development default is debug
        team
      end

      # sqa reports fetch fallbacks with Kernel#warn; that belongs in the tool
      # result, not on screen mid-answer. Shown with --debug.
      def quietly
        return yield if options[:debug]

        original = $stderr
        $stderr  = StringIO.new
        yield
      ensure
        $stderr = original if original
      end

      def repl
        Readline.completion_proc = proc { [] }
        while (input = next_input)
          dispatch(input.strip)
        end
        notice("Goodbye!", :cyan)
        0
      end

      # @return [String, nil] nil when the user is leaving
      def next_input
        line = Readline.readline(prompt, true)
        line unless line.nil? || command_for(line) == :exit
      rescue Interrupt
        @out.puts
        nil
      end

      def dispatch(input)
        return if input.empty?

        @refresh.report&.then { notice(it.line, it.style) } # how the startup refresh ended, once
        command_for(input) == :reset ? reset_conversation : answer(input)
        @out.puts
      end

      def reset_conversation
        @agent.reset
        notice("New conversation started.", :yellow)
      end

      def answer(input)
        @out.puts("", @paint.call("Advisor ▸", :bold, :magenta))
        @stream = output_stream
        ask_team(input)
      rescue Interrupt
        notice("[Interrupted]", :yellow)
      rescue StandardError => e
        notice("Error: #{e.message}", :red)
      ensure
        @stream&.flush
        @stream = nil
      end

      # The team's answer streams into the output; sqa's warnings stay hidden.
      def ask_team(input)
        quietly { @agent.ask(input) { |chunk| @stream.write(chunk.content.to_s) } }
      end

      # Prints a styled status line after whatever the answer stream holds.
      def notice(text, *styles)
        @stream&.flush
        @out.puts(@paint.call(text, *styles))
      end

      # Styled Markdown on a color terminal; raw Markdown when piped or --no-color.
      def output_stream
        return PlainStream.new(@out) unless options[:color]

        Terminal::MarkdownStream.new(out: @out, painter: @paint, width: Terminal.screen_width(@out),
                                     images: Terminal::InlineImage.for(@out))
      end

      # Passes text straight through, ending on a line boundary.
      class PlainStream
        def initialize(out)
          @out = out
          @at_line_start = true
        end

        def write(text)
          return self if text.empty?

          @out.print(text)
          @at_line_start = text.end_with?("\n")
          self
        end

        def flush
          @out.puts unless @at_line_start
          @at_line_start = true
          self
        end
      end
    end
  end
end
