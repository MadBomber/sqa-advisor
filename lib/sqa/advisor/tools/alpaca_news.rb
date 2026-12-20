# frozen_string_literal: true

require "httparty"

module SQA
  module Advisor
    module Tools
      # Recent headlines from Alpaca's news API (Benzinga's feed). The free
      # Basic plan includes it; the keys are the ones sqa uses for daily bars
      # (APCA_API_KEY_ID, APCA_API_SECRET_KEY).
      module AlpacaNews
        NAME = "Alpaca (Benzinga news)"
        URL  = "https://data.alpaca.markets/v1beta1/news"

        # @param env [#[]] injectable for tests
        # @return [Hash{String => String}] Alpaca's authentication headers
        # @raise [RuntimeError] when either key is missing
        def self.headers(env = ENV)
          id     = env["APCA_API_KEY_ID"].to_s
          secret = env["APCA_API_SECRET_KEY"].to_s
          raise "no API keys (set APCA_API_KEY_ID and APCA_API_SECRET_KEY)" if id.empty? || secret.empty?

          { "APCA-API-KEY-ID" => id, "APCA-API-SECRET-KEY" => secret }
        end

        # @param response [#code, #body] Alpaca's answer
        # @param limit [Integer]
        # @return [Array<String>] the headlines
        # @raise [RuntimeError] for an HTTP error or no headlines
        def self.read(response, limit)
          body = response.body.to_s
          raise "HTTP #{response.code}: #{body[0, 120]}" unless response.code == 200

          headlines(JSON.parse(body), limit)
        end

        # @param body [Hash] Alpaca's parsed answer
        # @param limit [Integer]
        # @return [Array<String>] the headlines
        # @raise [RuntimeError] when there are none
        def self.headlines(body, limit)
          SourceChain.present!(Array(body["news"]).filter_map { it["headline"] }).first(limit)
        end

        # @param symbol [String]
        # @param limit [Integer]
        # @return [Array<String>] the newest headlines for symbol
        def alpaca_headlines(symbol, limit)
          AlpacaNews.read(HTTParty.get(URL, query: { symbols: symbol, limit: limit, sort: "desc" },
                                            headers: AlpacaNews.headers, timeout: 10), limit)
        end
      end
    end
  end
end
