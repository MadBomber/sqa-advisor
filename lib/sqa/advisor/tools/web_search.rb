# frozen_string_literal: true

require "httparty"
require "uri"

module SQA
  module Advisor
    module Tools
      class WebSearch < RubyLLM::Tool
        description "Search the web via DuckDuckGo for quick factual lookups, company descriptions, " \
                    "definitions, and brief answers. Works best for direct factual queries. " \
                    "For company financials use StockInfo/StockPrice; for news use StockNewsSentiment; " \
                    "for background context use Wikipedia."

        param :query,
              desc: "A factual search query (e.g. 'what is EBITDA', " \
                    "'Apple Inc description', 'Warren Buffett')"

        TEXT_FIELDS = {
          answer: "Answer", abstract: "Abstract", source: "AbstractSource", abstract_url: "AbstractURL", definition: "Definition"
        }.freeze
        RELATED_TOPICS = 5
        MIN_TOPIC_LENGTH = 21

        HEADERS = {
          "User-Agent" => "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
          "Accept" => "application/json",
          "Accept-Language" => "en-US,en;q=0.9"
        }.freeze

        def execute(query:)
          response = HTTParty.get(
            "https://api.duckduckgo.com/",
            query: {
              q: query,
              format: "json",
              no_redirect: 1,
              no_html: 1,
              skip_disambig: 1
            },
            headers: HEADERS,
            timeout: 10
          )

          raise "HTTP #{response.code}" unless response.success?

          data   = JSON.parse(response.body)
          result = extract_result(query, data)

          if result.nil?
            return "No direct answer found for '#{query}'. " \
                   "For financial data use StockInfo or StockPrice. " \
                   "For background, use Wikipedia."
          end

          JSON.generate(result)
        rescue StandardError => e
          "Web search error for '#{query}': #{e.message}"
        end

        private

        # The answer for the query, or nil when DuckDuckGo had nothing.
        #
        # @param query [String]
        # @param data [Hash] the DuckDuckGo Instant Answer response
        # @return [Hash, nil]
        def extract_result(query, data)
          found = self.class.answer_fields(data)
          found.empty? ? nil : { query: query, **found }
        end

        class << self
          # The answer's non-blank text fields and its related topics.
          #
          # @param data [Hash] the DuckDuckGo Instant Answer response
          # @return [Hash]
          def answer_fields(data)
            found  = TEXT_FIELDS.to_h { |out, key| [out, data[key].to_s.strip] }.reject { |_, text| text.empty? }
            topics = related_topics(data["RelatedTopics"])
            topics.empty? ? found : found.merge(related_topics: topics)
          end

          # @param topics [Array, nil] RelatedTopics entries; groups and short ones are skipped
          # @return [Array<Hash>] up to RELATED_TOPICS {text:, url:}
          def related_topics(topics)
            Array(topics).select { it.is_a?(Hash) && it["Text"].to_s.length >= MIN_TOPIC_LENGTH }
                         .first(RELATED_TOPICS).map { { text: it["Text"], url: it["FirstURL"] }.compact }
          end
        end
      end
    end
  end
end
