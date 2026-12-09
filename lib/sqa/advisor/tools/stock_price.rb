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

        # rubocop:disable-next Metrics/AbcSize -- data-extraction method; score reflects field count, not logical complexity (see Rakefile FLOG_EXCEPTIONS)
        def live_quote(symbol)
          data   = quote_summary(symbol, %w[price summaryDetail defaultKeyStatistics])

          price  = data["price"]              || {}
          detail = data["summaryDetail"]      || {}
          stats  = data["defaultKeyStatistics"] || {}

          {
            symbol: symbol,
            name: price["shortName"] || price["longName"],
            currency: price["currency"],
            exchange: price["exchangeName"],
            current_price: raw_value(price, "regularMarketPrice"),
            open: raw_value(price, "regularMarketOpen"),
            day_high: raw_value(price, "regularMarketDayHigh"),
            day_low: raw_value(price, "regularMarketDayLow"),
            previous_close: raw_value(price, "regularMarketPreviousClose"),
            change: raw_value(price, "regularMarketChange")&.then { |v| v.round(4) },
            change_percent: raw_value(price, "regularMarketChangePercent")&.then do |v|
              "#{(v * 100).round(2)}%"
            end,
            volume: raw_value(price, "regularMarketVolume"),
            avg_volume_3m: raw_value(detail, "averageVolume"),
            market_cap: format_large_number(raw_value(price, "marketCap")),
            pe_ratio_ttm: raw_value(detail, "trailingPE")&.then { |v| v.round(2) },
            forward_pe: raw_value(detail, "forwardPE")&.then { |v| v.round(2) },
            eps_ttm: raw_value(stats,  "trailingEps")&.then { |v| v.round(2) },
            week_52_high: raw_value(detail, "fiftyTwoWeekHigh"),
            week_52_low: raw_value(detail, "fiftyTwoWeekLow"),
            beta: raw_value(detail, "beta")&.then { |v| v.round(2) },
            price_to_book: raw_value(stats,  "priceToBook")&.then { |v| v.round(2) },
            timestamp: Time.now.utc.strftime("%Y-%m-%d %H:%M UTC")
          }.compact
        end
      end
    end
  end
end
