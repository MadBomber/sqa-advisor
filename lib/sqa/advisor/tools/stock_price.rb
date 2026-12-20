# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockPrice < RubyLLM::Tool
        include YahooFinance
        include PriceHistory

        description "Get a stock's price and key market metrics. The price comes from SQA's market store " \
                    "(sqa.db), brought up to date first: the latest daily close and its date, change from " \
                    "the previous close, 52-week range, average volume and trailing returns. When Yahoo " \
                    "Finance answers, a `live` section adds the intraday price, market cap, P/E, EPS and " \
                    "beta; when it does not, the stored close still stands. Outside market hours the " \
                    "latest stored close is the current price."

        PRICE_FIELDS = {
          currency: "currency", exchange: "exchangeName", current_price: "regularMarketPrice",
          open: "regularMarketOpen", day_high: "regularMarketDayHigh", day_low: "regularMarketDayLow",
          previous_close: "regularMarketPreviousClose", change: ["regularMarketChange", :round_4],
          change_percent: ["regularMarketChangePercent", :percent], volume: "regularMarketVolume",
          market_cap: ["marketCap", :large]
        }.freeze
        DETAIL_FIELDS = {
          avg_volume_3m: "averageVolume", pe_ratio_ttm: ["trailingPE", :round_2], forward_pe: ["forwardPE", :round_2],
          week_52_high: "fiftyTwoWeekHigh", week_52_low: "fiftyTwoWeekLow", beta: ["beta", :round_2]
        }.freeze
        STATS_FIELDS = { eps_ttm: ["trailingEps", :round_2], price_to_book: ["priceToBook", :round_2] }.freeze

        NO_LIVE_FIELDS = "Market cap, P/E, EPS, beta and intraday prices need the live quote and are not " \
                         "included; the price is the latest stored daily close."

        STORE_SOURCE = "SQA market store (daily bars)"

        # Failures of this tool do not close the Yahoo source in FailureGuard:
        # its price comes from the market store, so Yahoo rate limits do not stop it.
        def self.failure_source = "Stock Price"

        # The stored quote, with Yahoo's live fields when Yahoo answers; the
        # live quote alone when the store has nothing and cannot fetch.
        def execute(symbol:)
          symbol = symbol.upcase.strip
          JSON.generate(stored_quote(symbol))
        rescue StandardError => e
          live_only(symbol, e)
        end

        # The quote from stored daily bars (refreshed first), plus the live
        # fields or why they are missing.
        #
        # @param symbol [String]
        # @return [Hash]
        # @raise [StandardError] when nothing is stored and nothing can be fetched
        def stored_quote(symbol)
          rows = price_history(symbol, range: "1y")
          raise "no stored daily bars" if rows.empty?

          { symbol: symbol, source: STORE_SOURCE, **PriceStats.summary(rows), **live_section(symbol) }
        end

        # @return [Hash] live: Yahoo's quote, or live_quote_error and a note when Yahoo fails
        def live_section(symbol)
          { live: live_quote(symbol) }
        rescue StandardError => e
          { live_quote_error: e.message, note: NO_LIVE_FIELDS }
        end

        # @param symbol [String]
        # @param stored_error [Exception] why the stored quote failed
        # @return [String] Yahoo's quote as JSON, or an error naming both failures
        def live_only(symbol, stored_error)
          reason = stored_error.message
          JSON.generate({ **live_quote(symbol), source: "Yahoo Finance (live)", stored_error: reason })
        rescue StandardError => e
          "Error fetching stock price for #{symbol}: stored price history is unavailable " \
          "(#{reason}) and the live quote failed: #{e.message}"
        end

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, MSFT, GOOGL, BRK-B)"

        private

        def live_quote(symbol)
          data   = quote_summary(symbol, %w[price summaryDetail defaultKeyStatistics])

          price  = data["price"] || {}

          { symbol: symbol, name: price["shortName"] || price["longName"], **fields(price, PRICE_FIELDS),
            **fields(data["summaryDetail"], DETAIL_FIELDS), **fields(data["defaultKeyStatistics"], STATS_FIELDS),
            timestamp: Time.now.utc.strftime("%Y-%m-%d %H:%M UTC") }.compact
        end
      end
    end
  end
end
