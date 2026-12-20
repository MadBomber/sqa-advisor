# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # Figures from Finviz's quote page through sqa's SQA::Finviz: free, no
      # key, one request per ticker an hour (shared by every tool that asks).
      # Values are shown as Finviz formats them ("1.75B", "15.98%"); "-" means
      # Finviz has none and is left out.
      module FinvizSource
        NAME = "Finviz"

        # @param symbol [String]
        # @return [SQA::Finviz::Quote]
        def finviz_quote(symbol) = SQA::Finviz.quote(symbol)

        # The named snapshot figures, without Finviz's "-" (none).
        #
        # @param quote [SQA::Finviz::Quote]
        # @param table [Hash{Symbol => Symbol}] output key => snapshot key
        # @return [Hash]
        def self.figures(quote, table)
          snapshot = quote.snapshot
          table.to_h { |out, key| [out, snapshot[key]] }.reject { |_, value| value.nil? || value == "-" || value.empty? }
        end
      end
    end
  end
end
