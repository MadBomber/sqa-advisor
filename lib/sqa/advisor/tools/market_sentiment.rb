# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # Who holds and who is betting against a stock, from Finviz: short
      # interest, insider and institutional ownership and their recent change,
      # insider transactions, the next earnings date and peers. None of the
      # other sources gives these for free.
      class MarketSentiment < RubyLLM::Tool
        include FinvizSource

        description "Market positioning for a stock, from Finviz: short interest (short float, short ratio " \
                    "in days to cover, shares short), float, insider and institutional ownership and their " \
                    "recent change, the latest insider buys and sales (with SEC filing links), the next " \
                    "earnings date, peer tickers and ETFs that hold it. Use it for crowding, squeeze risk, " \
                    "insider confidence and comparisons with peers."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, DJT)"
        param :trades, desc: "Insider transactions to include (default 10, max 25)", required: false

        FIELDS = {
          short_float: :short_float, short_ratio_days: :short_ratio, short_interest: :short_interest,
          shares_float: :shs_float, shares_outstanding: :shs_outstand, insider_ownership: :insider_own,
          insider_ownership_change_6m: :insider_trans, institutional_ownership: :inst_own,
          institutional_ownership_change_3m: :inst_trans, next_earnings: :earnings,
          average_volume: :avg_volume, relative_volume: :rel_volume
        }.freeze
        TRADE_FIELDS = %i[insider relationship date transaction cost shares value filing_url].freeze
        TRADES = 10
        NOTE = "Finviz figures, delayed. Short interest is reported twice a month, so it lags."

        def execute(symbol:, trades: nil)
          ticker = symbol.upcase.strip
          JSON.generate(MarketSentiment.positioning(finviz_quote(ticker), trade_limit(trades)))
        rescue StandardError => e
          "Error fetching market sentiment for #{ticker}: #{e.message}"
        end

        # @param quote [SQA::Finviz::Quote]
        # @param limit [Integer] insider transactions to keep
        # @return [Hash]
        def self.positioning(quote, limit)
          { symbol: quote.ticker, source: FinvizSource::NAME, company: quote.company,
            **FinvizSource.figures(quote, FIELDS),
            insider_trades: quote.insider_trades.first(limit).map { MarketSentiment.trade(it) },
            peers: quote.peers, held_by_etfs: quote.held_by, note: NOTE }
        end

        # @param trades [Object, nil] the caller's count
        # @return [Integer] TRADES when none was given, otherwise clamped to 0..25
        def trade_limit(trades) = trades.nil? ? TRADES : trades.to_i.clamp(0, 25)

        # @param trade [Hash] a Finviz insider transaction
        # @return [Hash] its reported fields, date as ISO 8601
        def self.trade(trade)
          trade.slice(*TRADE_FIELDS).merge(date: trade[:date]&.iso8601).compact
        end
      end
    end
  end
end
