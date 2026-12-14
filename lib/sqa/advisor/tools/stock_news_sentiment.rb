# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockNewsSentiment < RubyLLM::Tool
        include YahooFinance

        description "Fetch recent news headlines for a stock and classify each headline's " \
                    "sentiment as positive, neutral, or negative using AI analysis."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"
        param :count,  desc: "Number of headlines to analyze (default: 8, max: 15)", required: false

        CLASSIFIER_MODEL = "claude-haiku-4-5-20251001"

        def execute(symbol:, count: nil)
          symbol     = symbol.upcase.strip
          news_count = headline_limit(count)

          articles = search_news(symbol, count: news_count)
          return "No recent news found for #{symbol}." if articles.empty?

          classified = classify_sentiment(symbol, headlines(articles, news_count))
          JSON.generate({ symbol: symbol, headline_count: classified.size,
                          overall_sentiment: sentiment_summary(classified), news_with_sentiment: classified })
        rescue StandardError => e
          "Error fetching news sentiment for #{symbol}: #{e.message}"
        end

        # @param count [Object, nil] the caller's count
        # @return [Integer] 8 when none was given, otherwise clamped to 1..15
        def headline_limit(count)
          count.nil? ? 8 : count.to_i.clamp(1, 15)
        end

        # @param articles [Array<Hash>] Yahoo news entries
        # @param limit [Integer]
        # @return [Array<String>] up to limit titles
        def headlines(articles, limit)
          articles.map { |a| a["title"] }.compact.first(limit)
        end

        # The headlines with an AI-assigned sentiment each; all neutral when the
        # classifier fails or answers without a JSON array.
        #
        # @param symbol [String]
        # @param headlines [Array<String>]
        # @return [Array<Hash>] {"headline" =>, "sentiment" =>}
        def classify_sentiment(symbol, headlines)
          response = RubyLLM.chat(model: CLASSIFIER_MODEL).ask(sentiment_prompt(symbol, headlines))
          parse_classification(response.content, headlines)
        rescue StandardError
          all_neutral(headlines)
        end

        # @param symbol [String]
        # @param headlines [Array<String>]
        # @return [String] the classifier prompt
        def sentiment_prompt(symbol, headlines)
          <<~PROMPT
            You are a financial news sentiment classifier. Classify each headline below for #{symbol} stock as:
            - "positive": likely good news for investors (earnings beat, product launch, partnership, etc.)
            - "negative": likely bad news for investors (miss, lawsuit, downgrade, etc.)
            - "neutral": informational, mixed, or unclear impact

            Return ONLY a JSON array with no markdown, no explanation. Each element must have exactly two keys: "headline" (string) and "sentiment" (string).

            Headlines:
            #{headlines.each_with_index.map { |h, i| "#{i + 1}. #{h}" }.join("\n")}
          PROMPT
        end

        # @param content [String] the classifier's answer
        # @param headlines [Array<String>]
        # @return [Array<Hash>] the JSON array in the answer, or all headlines neutral
        # @raise [JSON::ParserError] when the array is not valid JSON
        def parse_classification(content, headlines)
          json_text = content.match(/\[.*\]/m)&.[](0)
          json_text ? JSON.parse(json_text) : all_neutral(headlines)
        end

        # @param headlines [Array<String>]
        # @return [Array<Hash>] every headline marked neutral
        def all_neutral(headlines)
          headlines.map { |h| { "headline" => h, "sentiment" => "neutral" } }
        end

        # @param classified [Array<Hash>] classify_sentiment's result
        # @return [String] the overall mood of the headlines
        def sentiment_summary(classified)
          counts = classified.map { |r| r["sentiment"] }.tally
          sentiment_label(*%w[positive negative neutral].map { counts.fetch(it, 0) })
        end

        # @param pos [Integer] positive headlines
        # @param neg [Integer] negative headlines
        # @param neu [Integer] neutral headlines
        # @return [String]
        def sentiment_label(pos, neg, neu)
          if pos > neg + neu
            "Predominantly positive"
          elsif neg > pos + neu
            "Predominantly negative"
          elsif pos > neg
            "Slightly positive"
          elsif neg > pos
            "Slightly negative"
          else
            "Mixed / neutral"
          end
        end
      end
    end
  end
end
