# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # Tries a tool's data sources in order and answers from the first that
      # returns something. A source fails by raising (a missing key, an HTTP
      # error, a rate limit, or no rows); its message is kept, so the answer
      # says which sources were passed over and why, and an all-fail answer
      # is one "Error fetching ..." string that names every source.
      #
      # A tool including this names its own FailureGuard source (its class
      # name), so a Yahoo outage does not close it along with Yahoo-only tools.
      module SourceChain
        # @param what [String] the data asked for, as in "income statement"
        # @param symbol [String]
        # @param attempts [Array<Array(String, #call)>] source name and a
        #   callable returning the answer's Hash
        # @return [String] JSON of the first answer, or an error string
        def first_answer(what, symbol, attempts)
          failures = {}
          attempts.each do |name, fetch|
            return JSON.generate(SourceChain.answered(symbol, name, fetch.call, failures))
          rescue StandardError => e
            failures[name] = e.message
          end
          SourceChain.all_failed(what, symbol, failures)
        end

        # @param data [Hash] the source's answer
        # @param failures [Hash{String => String}] sources tried before it
        # @return [Hash]
        def self.answered(symbol, name, data, failures)
          answer = { symbol: symbol, source: name, **data }
          failures.empty? ? answer : answer.merge(sources_unavailable: failures)
        end

        # @return [String] the error naming each source's failure
        def self.all_failed(what, symbol, failures)
          "Error fetching #{what} for #{symbol}: #{failures.map { |name, why| "#{name}: #{why}" }.join('; ')}"
        end

        # @param rows [Array]
        # @return [Array] rows
        # @raise [RuntimeError] when there are none
        def self.present!(rows)
          raise "returned no data" if rows.nil? || rows.empty?

          rows
        end
      end
    end
  end
end
