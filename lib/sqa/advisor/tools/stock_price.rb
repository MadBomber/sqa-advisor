# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class StockPrice < RubyLLM::Tool
        include YahooFinance
        include PriceHistory

        description "Get the current stock price and key market metrics for a ticker symbol. " \
                    "Returns price, change, volume, market cap, 52-week range, P/E ratio, beta, and EPS. " \
                    "If the live quote is unavailable, returns the same price statistics computed from " \
                    "SQA's stored daily bars (last close, 52-week range, average volume, trailing returns)."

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
                         "included; the price is the last stored daily close, not a live price."

        # Failures of this tool do not close the Yahoo source in FailureGuard:
        # it answers from the market store when Yahoo is rate-limiting.
        def self.failure_source = "Stock Price"

        def execute(symbol:)
          symbol = symbol.upcase.strip
          JSON.generate(live_quote(symbol))
        rescue StandardError => e
          stored_quote(symbol, e)
        end

        # The quote rebuilt from stored daily bars, as JSON, or an error string.
        #
        # @param symbol [String]
        # @param live_error [Exception] why the live quote failed
        # @return [String]
        def stored_quote(symbol, live_error)
          rows = price_history(symbol, range: "1y")
          raise "no stored daily bars" if rows.empty?

          JSON.generate({ symbol: symbol, source: "SQA market store (daily bars)",
                          live_quote_error: live_error.message, **PriceStats.summary(rows), note: NO_LIVE_FIELDS })
        rescue StandardError => e
          "Error fetching stock price for #{symbol}: #{live_error.message}; " \
          "stored price history is also unavailable: #{e.message}"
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
