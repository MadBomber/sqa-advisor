# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    # Stops the agent from retrying tool calls that cannot succeed.
    #
    # Left alone, a model facing a rate-limited data source calls the same tool
    # again and again, each call hitting the source and prolonging the limit.
    # A prompt asking it to stop is a suggestion; this is a rule:
    #
    # - a call that failed is not repeated with the same arguments in the
    #   same request;
    # - a rate-limited source is closed for COOLDOWN seconds, across requests;
    # - after `limit` failed calls to one source in a request, that source's
    #   tools are refused for the rest of the request; other sources still run,
    #   so a Yahoo outage cannot block Wikipedia or web search;
    # - after `total_limit` failed calls of any kind, no more tool calls run.
    #
    # A refused call returns a "Refused: ..." string the model reads as the
    # tool's result, telling it to answer with the data it already has.
    class FailureGuard
      DEFAULT_LIMIT       = 3  # failed calls per source, per request
      DEFAULT_TOTAL_LIMIT = 12 # failed calls of any source, per request
      COOLDOWN      = 120 # seconds
      RATE_LIMITED  = /too many requests|\b429\b|rate[- ]?limit/i
      ERROR_TEXT    = /\A\s*(error\b|refused:|[\w ]{0,40}\berror:)/i

      # The failure text in a tool result, or nil when it looks successful.
      # Tools report errors as "Error ...: reason" strings or {"error": ...}.
      def self.error_text(result)
        result = result.content if result.respond_to?(:content)
        return (result[:error] || result["error"])&.to_s if result.is_a?(Hash)

        text = result.to_s
        return json_error(text) if text.start_with?("{")

        text if text.match?(ERROR_TEXT)
      end

      def self.json_error(text)
        JSON.parse(text)["error"]&.to_s
      rescue JSON::ParserError
        nil
      end

      attr_reader :limit, :total_limit

      def initialize(limit: Integer(ENV.fetch("SQA_ADVISOR_FAILURE_LIMIT", DEFAULT_LIMIT)),
                     total_limit: DEFAULT_TOTAL_LIMIT,
                     clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
        @limit       = limit
        @total_limit = total_limit
        @clock       = clock
        @cooldowns   = {}
        @failed      = {}
        @by_source   = Hash.new(0)
      end

      # Start a new request. Cooldowns are kept: a rate limit outlives a question.
      def reset
        @failed    = {}
        @by_source = Hash.new(0)
        self
      end

      # @param source [String, nil] one source's count, or every source's when nil
      # @return [Integer] failed calls in this request
      def failures(source = nil)
        source ? @by_source[source] : @by_source.values.sum
      end

      # Runs the block unless the call is refused; records a failed result.
      # @return the block's result, or a refusal String
      def run(signature, source)
        refusal(signature, source) || yield.tap { |result| record(signature, source, result) }
      end

      # @return [String, nil] why the call must not run, or nil when it may
      def refusal(signature, source)
        if (reason = @failed[signature])
          return "Refused: this exact call already failed in this request (#{reason}). Retrying cannot " \
                 "help. Continue without this data and tell the user it was unavailable."
        end
        if (wait = cooldown_left(source)).positive?
          return "Refused: #{source} is rate-limiting requests (cooling down for #{wait.ceil}s more). " \
                 "Do not call #{source} tools again in this request; answer with the data you have and " \
                 "tell the user which data was unavailable."
        end
        limit_refusal(source)
      end

      # @return [String, nil] a refusal once the source's or the request's failure limit is reached
      def limit_refusal(source)
        if failures >= total_limit
          "Refused: #{total_limit} tool calls have already failed in this request. Stop calling tools " \
            "and answer with the data you have, stating plainly which data was unavailable."
        elsif failures(source) >= limit
          "Refused: #{limit} #{source} calls have already failed in this request. Do not call #{source} " \
            "tools again; other tools may still work."
        end
      end

      def record(signature, source, result)
        reason = self.class.error_text(result)
        return self unless reason && !reason.start_with?("Refused:")

        @failed[signature] = reason.strip
        @by_source[source] += 1
        @cooldowns[source] = @clock.call + COOLDOWN if reason.match?(RATE_LIMITED)
        self
      end

      def cooldown_left(source)
        until_time = @cooldowns[source]
        until_time ? until_time - @clock.call : 0
      end
    end

    # Extended onto each tool instance a team member (or the MCP server) is
    # given, so every call passes through one FailureGuard. Wraps #call rather than
    # #execute so RubyLLM still validates arguments against execute's signature.
    module GuardedTool
      # @param source [String, nil] the source the tool's failures count
      #   against. MCP tools all share
      #   one class, so they pass their server's name.
      def self.wrap(tool, guard, source: source_for(tool.class))
        tool.instance_variable_set(:@failure_guard, guard)
        tool.instance_variable_set(:@failure_source, source)
        tool.extend(self)
      end

      # Tools sharing the Yahoo mixin share Yahoo's rate limit, unless the tool
      # names its own source (`self.failure_source`) or tries other sources
      # after Yahoo (`Tools::SourceChain`), so it still works while Yahoo is
      # rate-limiting.
      def self.source_for(klass)
        return klass.failure_source if klass.respond_to?(:failure_source)
        return "Yahoo Finance" if klass.include?(Tools::YahooFinance) && !klass.include?(Tools::SourceChain)

        klass.name.split("::").last.gsub(/(?<=[a-z])(?=[A-Z])/, " ")
      end

      def call(tool_call: nil, **arguments)
        signature = [name, arguments.transform_keys(&:to_s).sort]
        @failure_guard.run(signature, @failure_source) { super }
      end
    end
  end
end
