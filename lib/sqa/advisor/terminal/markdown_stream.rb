# frozen_string_literal: true

module SQA
  module Advisor
    module Terminal
      # Renders streamed Markdown to a terminal one complete line at a time.
      #
      # Chunks arrive mid-word, so text is buffered until a newline; tables are
      # buffered until their last row so columns can be aligned (see Table).
      # Call #flush before printing anything else (a tool line, the prompt).
      class MarkdownStream
        FENCE     = /\A\s*```/
        HRULE     = /\A\s*([-*_])(\s*\1){2,}\s*\z/
        IMAGE     = /\A\s*!\[([^\]]*)\]\(([^)\s]+\.png)\)\s*\z/i

        # Line patterns and the private method that renders each; the first match wins.
        BLOCKS = [
          [/\A(\#{1,6})\s+(.*?)\s*#*\s*\z/, :render_heading],
          [/\A\s*>\s?(.*)\z/, :render_quote],
          [/\A(\s*)[-*+]\s+(.*)\z/, :render_bullet],
          [/\A(\s*)(\d+[.)])\s+(.*)\z/, :render_item]
        ].freeze

        # Inline spans, applied in order: `code`, **bold** / __bold__, *italic*.
        SPANS = [
          [/`([^`]+)`/, :green],
          [/\*\*(.+?)\*\*|__(.+?)__/, :bold],
          [/(?<![*\w])\*(?!\s)([^*]+?)\*(?![*\w])/, :italic]
        ].freeze

        # Heading level => [underline character, color]; deeper levels are not underlined.
        HEADINGS = { 1 => ["═", :cyan], 2 => ["─", :cyan] }.freeze

        # @param images [#call, nil] Shows an image file inline (see InlineImage);
        #   nil prints Markdown image lines as text
        def initialize(out:, painter:, width:, images: nil)
          @out     = out
          @paint   = painter
          @width   = width
          @images  = images
          @buffer  = +""
          @table   = []
          @in_code = false
        end

        def write(text)
          @buffer << text.to_s
          while (newline = @buffer.index("\n"))
            process(@buffer.slice!(0..newline).chomp)
          end
          self
        end

        # Emits any partial line and pending table.
        def flush
          process(@buffer.slice!(0..)) unless @buffer.empty?
          flush_table
          @out.flush if @out.respond_to?(:flush)
          self
        end

        # Renders one Markdown line (outside tables and code blocks).
        def render_line(line)
          return @paint.call("─" * @width, :blue) if line.match?(HRULE)

          BLOCKS.each do |pattern, renderer|
            match = pattern.match(line)
            return send(renderer, *match.captures) if match
          end
          Terminal.wrap(inline(line), @width)
        end

        # Box-drawn, aligned table; cells wrap when the table is too wide.
        # Falls back to styled raw rows only if even that cannot fit.
        def render_table(lines)
          rows = Table.parse(lines).map { |row| inline_row(row) }
          rows[0] = rows.first.map { |cell| @paint.call(cell, :bold, :cyan) } if rows.any?
          Table.new(rows, painter: @paint, width: @width).render || lines.map { |line| inline(line) }
        end

        # Applies the inline SPANS.
        def inline(text)
          SPANS.reduce(text) { |styled, (pattern, style)| style_span(styled, pattern, style) }
        end

        private

        def inline_row(row)
          row.map { |cell| inline(cell) }
        end

        def style_span(text, pattern, style)
          text.gsub(pattern) { @paint.call(Regexp.last_match.captures.compact.first, style) }
        end

        def process(line)
          return process_code(line) if @in_code || line.match?(FENCE)
          return @table << line if line.match?(Table::ROW)

          flush_table
          return if show_image(line)

          emit(render_line(line))
        end

        # Draws a lone `![alt](file.png)` line as the image itself when an
        # image display is set and the file exists.
        #
        # @return [Boolean] true when the image was shown
        def show_image(line)
          path = @images && line[IMAGE, 2]
          return false unless path && File.file?(path)

          @out.flush if @out.respond_to?(:flush)
          @images.call(path) ? true : false
        rescue StandardError
          false
        end

        def process_code(line)
          flush_table
          return @in_code = !@in_code if line.match?(FENCE)

          emit("  #{@paint.call(line, :green)}")
        end

        def flush_table
          return if @table.empty?

          render_table(@table).each { |line| emit(line) }
          @table.clear
        end

        def emit(text)
          @out.puts(text)
        end

        def render_heading(hashes, text)
          rule_char, color = HEADINGS.fetch(hashes.size, [nil, :yellow])
          title = @paint.call(inline(text), :bold, color)
          return title unless rule_char

          "#{title}\n#{@paint.call(rule_char * [Terminal.display_width(text), @width].min, color)}"
        end

        def render_quote(text)
          bar = @paint.call("▌", :yellow)
          Terminal.wrap_lines(inline(text), @width - 2).map { |line| "#{bar} #{line}" }.join("\n")
        end

        def render_bullet(indent, text)
          render_item(indent, "•", text)
        end

        def render_item(indent, marker, text)
          hang = " " * (indent.size + Terminal.display_width(marker) + 1)
          Terminal.wrap("#{indent}#{@paint.call(marker, :cyan, :bold)} #{inline(text)}", @width, indent: hang)
        end
      end
    end
  end
end
