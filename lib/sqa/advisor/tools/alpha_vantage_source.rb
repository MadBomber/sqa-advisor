# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # Fundamentals and news from Alpha Vantage, through sqa's AlphaVantageAPI.
      # The free key allows 25 requests a day and one a second, so each answer
      # is kept for the rest of the process (OVERVIEW alone serves StockInfo,
      # StockDividends and StockRecommendations). Alpha Vantage reports
      # problems as an ordinary answer holding a message, read by kind:
      #
      # - the daily limit closes the source for COOLDOWN seconds;
      # - "spread out your requests" is retried once after PACE seconds;
      # - "premium endpoint" closes that one function for the process.
      #
      # Its daily-limit message quotes the API key, so every message is
      # redacted before it can reach a tool result (and so the model).
      module AlphaVantageSource
        NAME      = "Alpha Vantage"
        KEY_NAMES = %w[AV_API_KEY ALPHAVANTAGE_API_KEY].freeze
        COOLDOWN  = 3_600
        PACE      = 1.2
        MESSAGES  = ["Error Message", "Information", "Note", :error].freeze
        MISSING   = ["None", "-", ""].freeze
        KINDS     = { daily: /requests per day/i, too_fast: /spreading out|per second/i, premium: /premium endpoint/i }.freeze

        # An Alpha Vantage answer that is a message, not data.
        class Refusal < StandardError
          # @return [Symbol] :daily, :too_fast, :premium or :error
          def kind = KINDS.find { |_, pattern| message.match?(pattern) }&.first || :error
        end

        @answers       = {}
        @refused       = {}
        @blocked_until = nil
        @mutex         = Mutex.new

        class << self
          attr_accessor :blocked_until
          attr_reader :refused

          # One Alpha Vantage function's answer, from memory when asked before.
          #
          # @param function [Symbol] an AlphaVantageAPI endpoint, e.g. :overview
          # @param args [Hash] its arguments
          # @param env [#[]] injectable for tests
          # @param pause [#call] waits before the one retry; injectable for tests
          # @return [Hash]
          # @raise [RuntimeError] without a key, during a cooldown, or for a message answer
          def query(function, env: ENV, pause: ->(seconds) { sleep(seconds) }, **args)
            @mutex.synchronize do
              @answers.fetch([function, args]) do
                @answers[[function, args]] = request(-> { client(env).public_send(function, **args) }, function, pause)
              end
            end
          end

          # Forget the answers, refused functions and any cooldown.
          def reset!
            @answers.clear
            @refused.clear
            self.blocked_until = nil
          end

          # @param env [#[]]
          # @return [String] the API key
          # @raise [RuntimeError] when none is set
          def key(env = ENV)
            KEY_NAMES.filter_map { env[it].to_s.then { |value| value unless value.empty? } }.first ||
              raise("no API key (set AV_API_KEY or ALPHAVANTAGE_API_KEY)")
          end

          # @param body [Object] a parsed answer
          # @return [Hash] body
          # @raise [Refusal] for a message answer, redacted
          # @raise [RuntimeError] for an empty answer
          def check!(body)
            raise "returned no data" unless body.is_a?(Hash) && !body.empty?

            message = MESSAGES.filter_map { body[it] }.first
            message ? raise(Refusal, redact(message.to_s)) : body
          end

          # @param message [String]
          # @return [String] message without the API key it may quote
          def redact(message)
            message.gsub(/(API key as )\S+/i, '\1[redacted]')
          end

          # @param record [Hash{String => String}] an Alpha Vantage record (all strings)
          # @return [Hash] numbers as Floats, "None" and the like as nil
          def numbers(record)
            record.transform_values { number(it) }
          end

          # @param value [Object]
          # @return [Float, String, nil]
          def number(value)
            return value unless value.is_a?(String)
            return nil if MISSING.include?(value)

            Float(value, exception: false) || value
          end

          # Calls Alpha Vantage, retrying once when asked to slow down, and
          # records a daily limit or a premium-only function.
          #
          # @param call [#call] makes the request
          # @param function [Symbol]
          # @param pause [#call]
          # @return [Hash]
          def request(call, function, pause, now: Time.now)
            check_open!(function, now)
            attempt(call, pause)
          rescue Refusal => e
            remember(e, function, now)
            raise
          end

          private

          def client(env) = AlphaVantageAPI.new(key(env))

          def attempt(call, pause)
            check!(call.call)
          rescue Refusal => e
            raise unless e.kind == :too_fast

            pause.call(PACE)
            check!(call.call)
          end

          def remember(refusal, function, now)
            case refusal.kind
            when :daily then self.blocked_until = now + COOLDOWN
            when :premium then @refused[function] = refusal.message
            end
          end

          def check_open!(function, now)
            raise "#{function} is not on this key's plan: #{@refused[function]}" if @refused.key?(function)

            wait = blocked_until && (blocked_until - now)
            raise "daily request limit reached; not retrying for #{wait.ceil}s" if wait&.positive?
          end
        end

        # OVERVIEW: profile, ratios, dividend and analyst figures, numbers parsed.
        #
        # @param symbol [String]
        # @return [Hash]
        def av_overview(symbol)
          AlphaVantageSource.numbers(AlphaVantageSource.query(:overview, symbol: symbol))
        end

        # The newest annual reports of one statement, numbers parsed.
        #
        # @param function [Symbol] :income_statement, :balance_sheet or :cash_flow
        # @param symbol [String]
        # @param years [Integer]
        # @return [Array<Hash>] newest first
        def av_annual_reports(function, symbol, years: 4)
          reports = AlphaVantageSource.query(function, symbol: symbol)["annualReports"]
          SourceChain.present!(reports).first(years).map { AlphaVantageSource.numbers(it) }
        end

        # @param symbol [String]
        # @param limit [Integer]
        # @return [Array<String>] the newest headlines
        def av_headlines(symbol, limit)
          feed = AlphaVantageSource.query(:news_sentiment, tickers: symbol, limit: 50)["feed"]
          SourceChain.present!(Array(feed).filter_map { it["title"] }).first(limit)
        end
      end
    end
  end
end
