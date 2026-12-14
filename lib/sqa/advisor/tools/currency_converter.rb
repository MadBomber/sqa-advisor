# frozen_string_literal: true

require "httparty"

module SQA
  module Advisor
    module Tools
      class CurrencyConverter < RubyLLM::Tool
        description "Convert an amount from one currency to another using live exchange rates. " \
                    "Supports all major world currencies (USD, EUR, GBP, JPY, CHF, CAD, AUD, etc.)."

        param :amount, desc: "The numeric amount to convert (e.g. 100, 1500.50)"
        param :base,   desc: "The source currency code (e.g. USD, EUR, GBP)"
        param :quote,  desc: "The target currency code (e.g. EUR, JPY, GBP)"

        RATES_URL = "https://api.frankfurter.app/latest"

        # The amount to convert and its currency pair.
        Request = Data.define(:amount, :base, :quote) do
          # @return [Request] codes upcased and stripped, amount as a Float
          # @raise [RuntimeError] unless the amount is positive
          def self.parse(amount:, base:, quote:)
            amt = amount.to_f
            raise "Amount must be a positive number" if amt <= 0

            new(amount: amt, base: base.upcase.strip, quote: quote.upcase.strip)
          end

          # @return [Hash] the Frankfurter query parameters
          def query = { from: base, to: quote, amount: amount }

          # The tool's output for a Frankfurter answer.
          #
          # @param data [Hash] the parsed Frankfurter response
          # @return [Hash]
          # @raise [RuntimeError] when the target currency is missing from the answer
          def convert(data)
            converted = data.dig("rates", quote)
            raise "Currency '#{quote}' not found in response" unless converted

            { amount: amount, from_currency: base, to_currency: quote, converted_amount: converted.round(4),
              exchange_rate: (converted / amount).round(6), rate_date: data["date"],
              formatted: "#{amount} #{base} = #{converted.round(2)} #{quote}" }
          end
        end

        def execute(amount:, base:, quote:)
          request = Request.parse(amount: amount, base: base, quote: quote)
          JSON.generate(request.convert(fetch_rates(request)))
        rescue StandardError => e
          "Currency conversion error: #{e.message}"
        end

        # The Frankfurter API's answer for the request.
        #
        # @param request [Request]
        # @return [Hash] the parsed response body
        # @raise [RuntimeError] on an HTTP failure or an API error message
        def fetch_rates(request)
          response = HTTParty.get(RATES_URL, query: request.query,
                                             headers: { "Accept" => "application/json" }, timeout: 10)
          rates_data(JsonReply.new(response).parse!(" from exchange rate API"))
        end

        # @param data [Hash] the parsed Frankfurter response
        # @return [Hash] the same data
        # @raise [RuntimeError] with the API's error message when it sent one
        def rates_data(data)
          error_msg = data["message"]
          raise error_msg if error_msg

          data
        end
      end
    end
  end
end
