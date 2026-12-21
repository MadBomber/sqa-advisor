# frozen_string_literal: true

module SQA
  module Advisor
    module Terminal
      # A Markdown pipe table drawn with box characters.
      #
      # When the natural column widths exceed the screen, the widest columns
      # are narrowed (never below MIN_COLUMN) and their cells word-wrap onto
      # several lines, with a rule between rows so multi-line rows stay legible.
      class Table
        MIN_COLUMN = 8 # preferred narrowest column
        TINY_COLUMN = 3 # last resort on very narrow screens
        ROW        = /\A\s*\|.*\|\s*\z/
        RULE_ROW   = /\A\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*\z/
        # A cell holding only dashes means "nothing here": drawn empty (easier to read).
        EMPTY_CELL = /\A[-‐‑‒–—―]+\z/
        # A cell holding only a small checkmark: drawn as the green ✅ (easier to read).
        CHECK_CELL = /\A[✓✔☑]\uFE0F?\z/
        CHECK      = "✅"

        # Cell strings per row from raw "| a | b |" lines, minus the |---| rule.
        def self.parse(lines)
          lines.grep_v(RULE_ROW).map { |line| split_row(line) }
        end

        def self.split_row(line)
          line.strip.delete_prefix("|").delete_suffix("|").split("|").map { cell(it.strip) }
        end

        # @param text [String] a stripped cell
        # @return [String] empty for a dash, ✅ for a small checkmark, otherwise the text
        def self.cell(text)
          return "" if text.match?(EMPTY_CELL)

          text.match?(CHECK_CELL) ? CHECK : text
        end

        # @param rows [Array<Array<String>>] header row first; cells may carry ANSI styling
        def initialize(rows, painter:, width:)
          columns = rows.map(&:size).max.to_i
          @rows   = rows.map { |row| row + Array.new(columns - row.size, "") }
          @paint  = painter
          @width  = width
        end

        # @return [Array<String>, nil] screen lines, or nil if even the narrowest layout cannot fit
        def render
          return nil if @rows.empty?

          natural = natural_widths
          room    = @width - overhead
          widths  = Table.column_widths(natural, room) || Table.column_widths(natural, room, minimum: TINY_COLUMN)
          widths && draw(widths)
        end

        # Shrinks the widest column one step at a time until the total fits.
        # @return [Array<Integer>, nil] nil when every column is at its floor and it still does not fit
        def self.column_widths(natural, available, minimum: MIN_COLUMN)
          widths = natural.dup
          floors = natural.map { |width| [width, minimum].min }
          while widths.sum > available
            index = shrinkable_index(widths, floors)
            return nil unless index

            widths[index] -= 1
          end
          widths
        end

        def self.shrinkable_index(widths, floors)
          candidates = widths.each_index.select { |index| widths[index] > floors[index] }
          candidates.max_by { |index| widths[index] }
        end

        def self.column_width(cells)
          cells.map { |cell| Terminal.display_width(cell) }.max
        end

        def natural_widths
          @rows.transpose.map { |column| Table.column_width(column) }
        end

        private

        # Borders and padding: "│ " before each column, " │" after the last.
        def overhead
          (3 * @rows.first.size) + 1
        end

        def draw(widths)
          header, *body = @rows.map { |row| row_lines(row, widths) }
          between = body.any? { |lines| lines.size > 1 } ? [rule(widths, "├", "┼", "┤")] : []

          [rule(widths, "┌", "┬", "┐"), *header, rule(widths, "├", "┼", "┤"),
           *body.each_with_index.flat_map { |lines, index| index.zero? ? lines : between + lines },
           rule(widths, "└", "┴", "┘")]
        end

        def row_lines(row, widths)
          cells  = row.each_with_index.map { |cell, index| Terminal.wrap_lines(cell, widths[index]) }
          height = cells.map(&:size).max
          bar    = @paint.call("│", :blue)
          (0...height).map { |line| bar + padded_cells(cells, widths, line).join(bar) + bar }
        end

        def padded_cells(cells, widths, line)
          cells.each_with_index.map do |cell_lines, index|
            text = cell_lines[line].to_s
            " #{text}#{' ' * (widths[index] - Terminal.display_width(text))} "
          end
        end

        def rule(widths, left, middle, right)
          @paint.call(left + widths.map { |width| "─" * (width + 2) }.join(middle) + right, :blue)
        end
      end
    end
  end
end
