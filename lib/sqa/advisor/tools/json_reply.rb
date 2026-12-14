# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # An HTTP response whose body is JSON.
      class JsonReply
        # @param response [#success?, #code, #body] e.g. an HTTParty::Response
        def initialize(response)
          @response = response
        end

        # @return [Boolean] true for a 2xx answer
        def ok? = @response.success?

        # The parsed body of a successful answer.
        #
        # @param source [String] appended to the error, e.g. " from Yahoo Finance"
        # @return [Object] the parsed body
        # @raise [RuntimeError] "HTTP <code><source>" unless the answer succeeded
        def parse!(source = "")
          raise "HTTP #{@response.code}#{source}" unless ok?

          JSON.parse(@response.body)
        end

        # The parsed body of a successful answer, otherwise the default.
        #
        # @param default [Object]
        # @return [Object]
        def data_or(default)
          ok? ? JSON.parse(@response.body) : default
        end
      end
    end
  end
end
