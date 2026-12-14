# frozen_string_literal: true

require "date"

module SQA
  module Advisor
    module Tools
      class DateTool < RubyLLM::Tool
        description "Parse and format dates. Input can be 'now', 'today', 'yesterday', 'tomorrow', " \
                    "or any date string (e.g. '2024-01-15', 'January 15 2024'). " \
                    "The format parameter uses strftime directives (default: '%A, %B %d, %Y')."

        param :input,  desc: "Date expression: 'now', 'today', 'yesterday', 'tomorrow', or a date string"
        param :format, desc: "strftime format string (default: '%A, %B %d, %Y %H:%M:%S')", required: false

        DEFAULT_FORMAT = "%A, %B %d, %Y %H:%M:%S"
        DAY = 86_400
        RELATIVE = /\A(\d+)\s+(day|week|month|year)s?\s+ago\z/
        NAMED = { "now" => :now, "today" => :now, "yesterday" => :yesterday, "tomorrow" => :tomorrow }.freeze

        # Times relative to one fixed UTC moment.
        Clock = Data.define(:now) do
          def yesterday = now - DAY
          def tomorrow = now + DAY

          # @param num [Integer]
          # @param unit [String] "day", "week", "month" or "year"
          # @return [Time] num units before now
          def ago(num, unit) = public_send(:"#{unit}s_ago", num)

          def days_ago(num) = now - (num * DAY)
          def weeks_ago(num) = days_ago(num * 7)

          # @return [Time] num months before now, the day clamped to that month's length
          def months_ago(num)
            year, month = ((now.year * 12) + now.month - 1 - num).divmod(12)
            month += 1
            moment(year, month, [now.day, Date.new(year, month, -1).day].min)
          end

          def years_ago(num) = moment(now.year - num, now.month, now.day)

          # @return [Time] the given UTC date at now's time of day
          def moment(year, month, day) = Time.utc(year, month, day, now.hour, now.min, now.sec)
        end

        def execute(input:, format: nil)
          time = resolve_time(input.to_s.strip.downcase)
          JSON.generate({ input: input, **date_fields(time, strftime_format(format)) })
        rescue StandardError => e
          "Error parsing date '#{input}': #{e.message}"
        end

        # @param format [String, nil] the caller's strftime format
        # @return [String] the format, or DEFAULT_FORMAT when none was given
        def strftime_format(format)
          [format, DEFAULT_FORMAT].compact.first
        end

        # @param time [Time]
        # @param fmt [String] strftime format for formatted_date
        # @return [Hash] the time formatted four ways
        def date_fields(time, fmt)
          {
            formatted_date: time.strftime(fmt),
            iso8601: time.strftime("%Y-%m-%dT%H:%M:%SZ"),
            unix_timestamp: time.to_i,
            day_of_week: time.strftime("%A")
          }
        end

        # @param expr [String] a downcased date expression
        # @param clock [Clock] the current UTC time
        # @return [Time] UTC
        def resolve_time(expr, clock = Clock.new(now: Time.now.utc))
          named = NAMED[expr]
          return clock.public_send(named) if named

          match = RELATIVE.match(expr)
          return clock.ago(match[1].to_i, match[2]) if match

          DateTime.parse(expr).to_time.utc
        end
      end
    end
  end
end
