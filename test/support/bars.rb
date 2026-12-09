# frozen_string_literal: true

require "date"

# Synthetic daily bars shaped like the market store's `prices` rows.
module Bars
  module_function

  # @param count [Integer] bars, one per calendar day from `start`
  # @param start [Date]
  # @param close [#call] index => close price
  def daily(count, start: Date.new(2025, 1, 1), close: ->(i) { 100 + (10 * Math.sin(i / 7.0)) + (i * 0.05) })
    (0...count).map do |i|
      price = close.call(i)
      { "timestamp" => (start + i).iso8601, "open_price" => price - 0.4, "high_price" => price + 1,
        "low_price" => price - 1, "close_price" => price, "adj_close_price" => price, "volume" => 1_000.0 + i }
    end
  end

  # Replaces a tool's store read with fixed rows, per symbol when given a Hash.
  def stub_history(tool, rows)
    tool.define_singleton_method(:price_history) do |symbol, **|
      rows.is_a?(Hash) ? rows.fetch(symbol) { raise SQA::DataFetchError, "no data for #{symbol}" } : rows
    end
    tool
  end
end
