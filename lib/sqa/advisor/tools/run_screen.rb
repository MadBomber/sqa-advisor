# frozen_string_literal: true

require "json"

module SQA
  module Advisor
    module Tools
      # Runs a stock screen over the market store: a saved one by name, or a
      # condition of the model's own.
      class RunScreen < RubyLLM::Tool
        include ScoutHelpers

        # The most rows a reply shows.
        MAX_ROWS = 25

        description "Screens the stocks in SQA's market store on their latest daily bar. Give a saved " \
                    "screen's name (ScreenCatalog lists them) or your own SQLite condition over prices and " \
                    "TA-Lib indicators named like close, volume, rsi_14, sma_50, sma_200_prev, roc_21, " \
                    "macd_12_26_9_hist, sma_20_volume (e.g. 'rsi_14 < 35 AND close > sma_200'). Without " \
                    "tickers it screens every stored stock. Returns the matching stocks with the columns used."

        param :name, desc: "A saved screen's name (instead of where)", required: false
        param :where, desc: "An SQLite condition (replaces the saved screen's, if a name is also given)",
                      required: false
        param :order, desc: "SQLite ORDER BY, e.g. 'roc_21 DESC' (optional)", required: false
        param :limit, desc: "The most stocks to return (default the screen's own, at most #{MAX_ROWS})",
                      required: false
        param :tickers, desc: "Comma-separated tickers to screen instead of the whole store (optional)",
                        required: false

        def execute(name: nil, where: nil, order: nil, limit: nil, tickers: nil)
          criteria = { where:, order:, limit: limit && Integer(limit).clamp(1, MAX_ROWS) }.compact
          screener = build(name.to_s.strip, criteria.merge(ScoutHelpers.tickers_option(tickers)))
          JSON.generate(RunScreen.reply(name, screener, screener.run))
        rescue KeyError
          "Error: there is no saved screen named #{name}; ScreenCatalog lists them."
        rescue StandardError => e
          "Error running the screen: #{e.message}"
        end

        # @param name [String] a saved screen's name, or empty for a condition of the model's own
        # @param options [Hash] screener keywords
        # @return [SQA::Screener]
        # @raise [ArgumentError] when neither a name nor a condition or order is given
        def build(name, options)
          universe = { stale: :keep, store: market_store }
          return SQA::Screener.named(name, path: screens_path, **options, **universe) unless name.empty?
          raise ArgumentError, "give a saved screen's name, or a where condition or order" unless
            options.key?(:where) || options.key?(:order)

          SQA::Screener.new(options.delete(:where), **options, **universe)
        end

        # @param name [String, nil]
        # @param screener [SQA::Screener]
        # @param rows [Array<Hash>]
        # @return [Hash]
        def self.reply(name, screener, rows)
          { screen: name.to_s.empty? ? "custom" : name, where: screener.where, order: screener.order,
            newest_bar: rows.map { it["timestamp"] }.max, returned: rows.size,
            rows: rows.first(MAX_ROWS).map { ScoutHelpers.tidy(it) },
            note: "Each stock is screened on its own newest stored bar (its timestamp)." }.compact
        end

        # @return [Pathname] the screens file sqa is configured to use
        def screens_path = SQA::Screener::Library.default_path
      end
    end
  end
end
