# frozen_string_literal: true

require "date"

module SQA
  module Advisor
    # Quote-style statistics computed from stored daily bars: the numbers a
    # live quote API reports (last close, day change, 52-week range, average
    # volume) plus trailing returns. Pure functions of oldest-first rows keyed
    # by the market store's `prices` columns, so nothing here touches the
    # network -- they still answer when Yahoo is rate-limiting.
    module PriceStats
      # Trailing-return windows: label => calendar months back from the last bar.
      RETURN_WINDOWS = { "1m" => 1, "3m" => 3, "6m" => 6, "1y" => 12 }.freeze
      AVG_VOLUME_BARS = 63 # about three months of trading days

      module_function

      # @param rows [Array<Hash>] oldest-first daily rows
      # @return [Hash] empty when rows is empty
      def summary(rows)
        return {} if rows.empty?

        last = rows.last
        { as_of: last["timestamp"], last_close: round(last["close_price"]),
          **day_change(rows), **week_52_range(rows),
          avg_volume_3m: average(rows.last(AVG_VOLUME_BARS).map { |row| row["volume"].to_f })&.round,
          returns: trailing_returns(rows) }
      end

      # Change from the previous bar's close.
      def day_change(rows)
        return {} if rows.size < 2

        previous, current = rows.last(2).map { |row| row["close_price"].to_f }
        { previous_close: round(previous), change: round(current - previous),
          change_percent: percent(current, previous) }
      end

      # Highest high and lowest low over the year ending at the last bar,
      # with their dates and the last close's distance from each.
      def week_52_range(rows)
        latest = rows.last
        year   = since(rows, months_before(latest, 12))
        high   = year.max_by { |row| row["high_price"].to_f }
        low    = year.min_by { |row| row["low_price"].to_f }
        last   = latest["close_price"].to_f

        { week_52_high: round(high["high_price"]), week_52_high_date: high["timestamp"],
          week_52_low: round(low["low_price"]), week_52_low_date: low["timestamp"],
          percent_from_52w_high: percent(last, high["high_price"].to_f),
          percent_from_52w_low: percent(last, low["low_price"].to_f),
          history_covers_full_year: Date.parse(rows.first["timestamp"]) <= months_before(latest, 12) }
      end

      # Percent change of the adjusted close over each RETURN_WINDOWS window
      # and year to date; nil where the stored history is too short.
      def trailing_returns(rows)
        last  = rows.last
        dates = RETURN_WINDOWS.transform_values { |months| months_before(last, months) }
        dates["ytd"] = Date.new(Date.parse(last["timestamp"]).year - 1, 12, 31)
        dates.transform_values { |date| return_since(rows, date) }
      end

      # @return [Float, nil] percent change from the last close on or before `date`
      def return_since(rows, date)
        start = rows.rfind { |row| Date.parse(row["timestamp"]) <= date }
        start && percent(adjusted(rows.last), adjusted(start))
      end

      # The rows within `months` of the last row's date; every row when months is nil.
      def within(rows, months)
        return rows if months.nil? || rows.empty?

        since(rows, months_before(rows.last, months))
      end

      def since(rows, date)
        rows.select { |row| Date.parse(row["timestamp"]) >= date }
      end

      def months_before(row, months)
        Date.parse(row["timestamp"]) << months
      end

      # The dividend/split adjusted close, or the plain close when absent.
      def adjusted(row)
        value = row["adj_close_price"]
        (value.is_a?(Numeric) ? value : row["close_price"]).to_f
      end

      def percent(current, base)
        base.to_f.zero? ? nil : ((current.to_f - base) / base * 100).round(2)
      end

      def average(values)
        values.empty? ? nil : values.sum / values.size
      end

      def round(value)
        value&.to_f&.round(4)
      end
    end
  end
end
