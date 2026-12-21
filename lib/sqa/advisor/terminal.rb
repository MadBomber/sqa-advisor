# frozen_string_literal: true

require "io/console"

module SQA
  module Advisor
    # Terminal presentation for the interactive CLI: ANSI styling, a streaming
    # Markdown renderer and a one-line-per-call tool reporter.
    module Terminal
      # SGR styling codes and OSC 8 hyperlink codes: both take no columns.
      ANSI_PATTERN = /\e\[[0-9;]*m|\e\]8;;[^\e]*\e\\/
      MAX_WIDTH    = 110

      # Wraps text in ANSI SGR codes. With `enabled: false` it returns text
      # untouched, so callers never branch on whether color is on.
      class Painter
        CODES = {
          bold: [1, 22], dim: [2, 22], italic: [3, 23], underline: [4, 24],
          red: [91, 39], green: [92, 39], yellow: [93, 39], blue: [94, 39],
          magenta: [95, 39], cyan: [96, 39], white: [97, 39]
        }.freeze

        attr_reader :enabled

        def initialize(enabled:)
          @enabled = enabled
        end

        def call(text, *styles)
          return text.to_s unless enabled && styles.any?

          "\e[#{sgr(styles, 0)}m#{text}\e[#{sgr(styles, 1)}m"
        end

        # A hyperlink the terminal opens on Cmd-click (OSC 8), showing only
        # the text, styled as a link. Its spaces do not break, so word wrap
        # keeps it on one line. With color off: "text (url)".
        #
        # @param text [String]
        # @param url [String]
        # @return [String]
        def link(text, url)
          return "#{text} (#{url})" unless enabled

          "\e]8;;#{url}\e\\#{call(text.tr(' ', "\u00A0"), :cyan, :underline)}\e]8;;\e\\"
        end

        private

        # index 0: the codes that switch styles on; 1: the codes that switch them off
        def sgr(styles, index)
          CODES.fetch_values(*styles).map { |pair| pair[index] }.uniq.join(";")
        end
      end

      WIDE    = /\p{Emoji_Presentation}|\uFE0F|\p{Han}|\p{Hiragana}|\p{Katakana}|\p{Hangul}/
      TOKENS  = /#{ANSI_PATTERN}|\X/
      SPACES  = / +/

      module_function

      # Columns the text occupies on screen: ANSI codes count 0, emoji 2.
      def display_width(text)
        text.to_s.gsub(ANSI_PATTERN, "").each_grapheme_cluster.sum { |cluster| cluster_width(cluster) }
      end

      def cluster_width(cluster)
        return 2 if cluster.match?(WIDE)
        return 0 if cluster.match?(/\A[\p{Mn}\p{Cf}]+\z/)

        1
      end

      # Usable line width, capped so long prose stays readable.
      def screen_width(io = $stdout, max: MAX_WIDTH)
        cols = io.respond_to?(:winsize) ? io.winsize.last : 80
        cols = 80 unless cols.to_i.positive?
        [cols, max].min
      rescue StandardError
        80
      end

      # Word-wraps text to `width` columns; see #wrap_lines.
      def wrap(text, width, indent: "")
        wrap_lines(text, width, indent: indent).join("\n")
      end

      # Greedy word wrap measured with display_width, so styled text wraps
      # where it will actually appear. Words longer than a line are broken;
      # styling open at a line end is closed there and reopened on the next
      # line. `indent` prefixes continuation lines.
      def wrap_lines(text, width, indent: "")
        room  = [width - display_width(indent), 1].max
        words = text.to_s.split(SPACES).flat_map { |word| hard_break(word, room) }
        carry_styles(fill_lines(words, width, indent))
      end

      def fill_lines(words, width, indent)
        words.each_with_object([+""]) do |word, lines|
          current = lines.last
          if current.empty? || display_width(current) + 1 + display_width(word) <= width
            current << " " unless current.empty?
            current << word
          else
            lines << "#{indent}#{word}"
          end
        end
      end

      # Splits a word wider than `width` into pieces that fit.
      def hard_break(word, width)
        return [word] if display_width(word) <= width

        word.scan(TOKENS).each_with_object([+""]) do |token, pieces|
          current = pieces.last
          if display_width(current + token) > width && display_width(current).positive?
            pieces << token.dup
          else
            current << token
          end
        end
      end

      # Ends every styled line with a reset and replays the codes seen so far
      # at the start of the next, so each line is styled on its own.
      def carry_styles(lines)
        seen = +""
        lines.map do |line|
          styled = "#{seen}#{line}"
          seen << line.scan(ANSI_PATTERN).join
          seen.empty? ? styled : "#{styled}\e[0m"
        end
      end
    end
  end
end

require_relative "terminal/table"
require_relative "terminal/markdown_stream"
require_relative "terminal/tool_reporter"
require_relative "terminal/team_reporter"
require_relative "terminal/inline_image"
