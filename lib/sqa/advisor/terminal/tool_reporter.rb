# frozen_string_literal: true

module SQA
  module Advisor
    module Terminal
      # Prints one line per tool call:
      #
      #   ⚙ Stock Price · HL … ✓ 0.4s
      #   ⚙ Stock Info · SLV … ✗ Too Many Requests
      #
      # Assumes tool calls run one at a time (RubyLLM's default).
      class ToolReporter
        def initialize(out:, painter:)
          @out   = out
          @paint = painter
        end

        # @return [IO] where lines go
        attr_reader :out

        # @return [Painter]
        attr_reader :paint

        # "sqa--advisor--tools--stock_price" (RubyLLM 2.x) or "stock_price" -> "Stock Price"
        def label(name)
          name.to_s.split("--").last.split("_").map(&:capitalize).join(" ")
        end

        # {symbol: "HL", range: "1y"} -> "HL · range=1y"
        def args_summary(arguments, max: 60)
          args   = Hash(arguments).transform_keys(&:to_s)
          symbol = args.delete("symbol")
          parts  = [symbol, *args.map { |k, v| "#{k}=#{v}" }].compact.map(&:to_s)
          truncate(parts.join(" · "), max)
        end

        # nil when the result looks successful, else a short reason.
        def error_message(result, max: 70)
          text = FailureGuard.error_text(result)
          text && truncate(short_reason(text).strip.gsub(/\s+/, " "), max)
        end

        # "Error fetching ...: Too Many Requests" -> "Too Many Requests";
        # "Refused: X is rate-limiting (...)"   -> "skipped: X is rate-limiting"
        def short_reason(text)
          refused = text[/\ARefused: ([^(.]+)/, 1]
          refused ? "skipped: #{refused}" : text.split(": ").last
        end

        def truncate(text, max)
          text.size > max ? "#{text[0, max - 1]}…" : text
        end

        def start(tool_call)
          summary = args_summary(tool_call.arguments)
          line    = "  #{@paint.call('⚙', :magenta)} #{@paint.call(label(tool_call.name), :bold)}"
          line   += " #{@paint.call('·', :blue)} #{summary}" unless summary.empty?
          @out.print("#{line} … ")
          @out.flush if @out.respond_to?(:flush)
        end

        def finish(result, elapsed)
          reason = error_message(result)
          @out.puts(reason ? @paint.call("✗ #{reason}", :red) : @paint.call(format("✓ %.1fs", elapsed), :green))
        end

        # Runs the tool between start and finish; returns the tool's result.
        def report(tool_call)
          start(tool_call)
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          result  = yield
          finish(result, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
          result
        rescue StandardError => e
          @out.puts(@paint.call("✗ #{e.message}", :red))
          raise
        end
      end
    end
  end
end
