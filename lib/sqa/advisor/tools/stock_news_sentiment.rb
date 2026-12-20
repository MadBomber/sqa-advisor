# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockNewsSentiment < RubyLLM::Tool
        include YahooFinance
        include SourceChain
        include AlpacaNews
        include AlphaVantageSource
        include FinvizSource

        description "Fetch recent news headlines for a stock and classify each headline's " \
                    "sentiment as positive, neutral, or negative using AI analysis. Headlines come from " \
                    "Yahoo Finance, then Alpaca (Benzinga), Finviz and Alpha Vantage; the answer's source says which."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL)"
        param :count,  desc: "Number of headlines to analyze (default: 8, max: 15)", required: false

        def execute(symbol:, count: nil)
          symbol = symbol.upcase.strip
          limit  = headline_limit(count)
          first_answer("news sentiment", symbol, [
                         ["Yahoo Finance", -> { sentiment(symbol, yahoo_headlines(symbol, limit)) }],
                         [AlpacaNews::NAME, -> { sentiment(symbol, alpaca_headlines(symbol, limit)) }],
                         [FinvizSource::NAME, -> { sentiment(symbol, finviz_headlines(symbol, limit)) }],
                         [AlphaVantageSource::NAME, -> { sentiment(symbol, av_headlines(symbol, limit)) }]
                       ])
        end

        # @param headlines [Array<String>] at least one
        # @return [Hash] the headlines, each classified, and their overall mood
        def sentiment(symbol, headlines)
          classified = classify_sentiment(symbol, headlines)
          { headline_count: classified.size, overall_sentiment: sentiment_summary(classified),
            news_with_sentiment: classified }
        end

        # @return [Array<String>] Yahoo's newest headlines
        # @raise [RuntimeError] when it has none
        def yahoo_headlines(symbol, limit)
          SourceChain.present!(headlines(search_news(symbol, count: limit), limit))
        end

        # @return [Array<String>] Finviz's newest headlines
        # @raise [RuntimeError] when it has none
        def finviz_headlines(symbol, limit)
          SourceChain.present!(finviz_quote(symbol).news.filter_map { it[:headline] }).first(limit)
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
          parse_classification(Helpers.ask(:sentiment, sentiment_prompt(symbol, headlines)), headlines)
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
