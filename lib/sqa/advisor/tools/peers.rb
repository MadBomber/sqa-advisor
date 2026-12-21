# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # A stock's peers and the ETFs that hold it, from Finviz, each marked
      # with whether the market store already has its prices.
      class Peers < RubyLLM::Tool
        include FinvizSource
        include ScoutHelpers

        NOTE = "Finviz's peer list and the ETFs holding the stock. A ticker not in the store needs " \
               "StoreTickers before RunScreen or Correlation can read it."

        description "A stock's sector, industry and peer companies, and the ETFs that hold it, from Finviz. " \
                    "Each ticker says whether SQA's market store has its prices yet. Use it to find stocks " \
                    "in the same business, and funds that give the same exposure."

        param :symbol, desc: "The stock ticker symbol (e.g. NVDA)"

        def execute(symbol:)
          ticker = symbol.upcase.strip
          JSON.generate(Peers.reply(finviz_quote(ticker), market_store))
        rescue StandardError => e
          "Error fetching peers for #{ticker}: #{e.message}"
        end

        # @param quote [SQA::Finviz::Quote]
        # @param store [SQA::Store::Market] for whether each ticker's prices are held
        # @return [Hash]
        def self.reply(quote, store)
          { symbol: quote.ticker, company: quote.company, sector: quote.sector, industry: quote.industry,
            country: quote.categories[:country], peers: marked(quote.peers, store),
            held_by_etfs: marked(quote.held_by, store), source: FinvizSource::NAME, note: NOTE }.compact
        end

        # @param tickers [Array<String>]
        # @param store [SQA::Store::Market]
        # @return [Array<Hash>] each ticker and whether the store has its prices
        def self.marked(tickers, store)
          Array(tickers).map { { ticker: it.upcase, in_store: store.price_count(it).positive? } }
        end
      end
    end
  end
end
