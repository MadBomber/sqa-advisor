# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # The user's portfolios from SQA's portfolio store: what they hold and
      # watch, so suggestions can avoid piling onto what they already own.
      class Holdings < RubyLLM::Tool
        NOTE = "From the user's own portfolio store. 'real' accounts hold real money, 'simulated' ones take " \
               "pretend trades, 'watchlist' ones only follow stocks."

        description "The user's portfolios (real accounts, simulated ones and watchlists) and the stocks in " \
                    "each, with shares and average cost. Use it to see what the user already owns before " \
                    "suggesting stocks, and compare candidates with the holdings through Correlation."

        def execute
          JSON.generate({ portfolios: Holdings.portfolios(portfolio_store), note: NOTE })
        rescue StandardError => e
          "Error reading the portfolios: #{e.message}"
        end

        # @param store [SQA::Store::Portfolio]
        # @return [Array<Hash>] each portfolio with its positions
        def self.portfolios(store)
          store.portfolios.map do |row|
            { name: row["name"], kind: row["kind"],
              positions: store.positions(row["id"]).map { Holdings.position(it) } }
          end
        end

        # @param row [Hash] a positions row
        # @return [Hash]
        def self.position(row)
          { ticker: row["ticker"].to_s.upcase, shares: row["shares"], average_cost: row["avg_cost"]&.round(4) }.compact
        end

        # @return [SQA::Store::Portfolio]
        def portfolio_store = SQA::Store.portfolio
      end
    end
  end
end
