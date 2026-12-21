# frozen_string_literal: true

require "test_helper"
require "stringio"

class TestTerminal < Minitest::Test
  Terminal = SQA::Advisor::Terminal

  def plain
    Terminal::Painter.new(enabled: false)
  end

  def stream(width: 80, enabled: false)
    out     = StringIO.new
    painter = enabled ? Terminal::Painter.new(enabled: true) : plain
    [Terminal::MarkdownStream.new(out: out, painter: painter, width: width), out]
  end

  # --- Painter / width -----------------------------------------------------

  def test_painter_disabled_returns_text
    assert_equal "hi", plain.call("hi", :bold)
  end

  def test_painter_wraps_in_sgr_codes
    assert_equal "\e[1;96mhi\e[22;39m", Terminal::Painter.new(enabled: true).call("hi", :bold, :cyan)
  end

  def test_display_width_ignores_ansi_and_counts_emoji_wide
    assert_equal 2, Terminal.display_width("\e[1mhi\e[22m")
    assert_equal 4, Terminal.display_width("⭐⭐")
    assert_equal 2, Terminal.display_width("⚠️")
  end

  def test_wrap_breaks_on_words_with_hanging_indent
    assert_equal "aaa bbb\n  ccc", Terminal.wrap("aaa bbb ccc", 7, indent: "  ")
  end

  # --- MarkdownStream ------------------------------------------------------

  def test_buffers_partial_lines_until_newline
    md, out = stream
    md.write("Hello wor")
    assert_equal "", out.string
    md.write("ld\nnext")
    assert_equal "Hello world\n", out.string
    md.flush
    assert_equal "Hello world\nnext\n", out.string
  end

  def test_inline_strips_markers
    md, = stream
    assert_equal "bold and code and it", md.inline("**bold** and `code` and *it*")
  end

  def test_headings_rules_bullets_and_quotes
    md, = stream(width: 10)
    assert_equal "Title\n═════", md.render_line("# Title")
    assert_equal "─" * 10, md.render_line("---")
    assert_equal "• item", md.render_line("- item")
    assert_equal "▌ note", md.render_line("> note")
  end

  def test_links_become_terminal_hyperlinks_that_never_wrap
    md, out = stream(enabled: true, width: 30)
    md.write("See [T 1Y Interactive Dashboard](file:///tmp/a/very/long/path/t-1y.html) now\n").flush
    line = out.string.lines.find { it.include?("\e]8;;") }

    assert_includes line, "\e]8;;file:///tmp/a/very/long/path/t-1y.html\e\\"
    assert_includes line, "T\u00A01Y\u00A0Interactive\u00A0Dashboard"
    refute_includes out.string, "](file:"
  end

  def test_links_without_color_show_their_url
    painter = SQA::Advisor::Terminal::Painter.new(enabled: false)

    assert_equal "site (https://x.io)", painter.link("site", "https://x.io")
  end

  def test_image_markdown_is_not_taken_for_a_link
    md, = stream

    assert_equal "![T](/no/such.png)", md.inline("![T](/no/such.png)")
  end

  def test_table_is_aligned_in_a_box
    md, out = stream
    md.write("| A | Bee |\n|---|---|\n| ⭐ | x |\nafter\n")
    expected = <<~TABLE
      ┌────┬─────┐
      │ A  │ Bee │
      ├────┼─────┤
      │ ⭐ │ x   │
      └────┴─────┘
      after
    TABLE
    assert_equal expected, out.string
  end

  def test_short_alignment_rows_dashes_and_checkmarks
    md, out = stream
    md.write("| Screen | T | VZ |\n|--------|:-:|:---:|\n| golden | ✓ | — |\n| aroon | - | ✔️ |\n").flush
    expected = <<~TABLE
      ┌────────┬────┬────┐
      │ Screen │ T  │ VZ │
      ├────────┼────┼────┤
      │ golden │ ✅ │    │
      │ aroon  │    │ ✅ │
      └────────┴────┴────┘
    TABLE
    assert_equal expected, out.string
  end

  def test_cell_keeps_text_that_only_contains_dashes_or_checks
    assert_equal "-5%", SQA::Advisor::Terminal::Table.cell("-5%")
    assert_equal "✓ yes", SQA::Advisor::Terminal::Table.cell("✓ yes")
    assert_equal "", SQA::Advisor::Terminal::Table.cell("--")
  end

  def test_table_wider_than_screen_falls_back_to_rows
    md, = stream(width: 10)
    assert_equal ["| a long cell | b |"], md.render_table(["| a long cell | b |"])
  end

  def test_code_fence_lines_are_indented_and_fences_dropped
    md, out = stream
    md.write("```\nSLV ≈ silver\n```\n")
    assert_equal "  SLV ≈ silver\n", out.string
  end

  def test_wide_table_wraps_cells_instead_of_falling_back
    md, out = stream(width: 30)
    md.write("| Attribute | PAAS | HL |\n|---|---|---|\n| Key Jurisdictions | Mexico, Peru, Bolivia | USA, Alaska |\n")
    md.flush
    lines = out.string.lines.map(&:chomp)

    refute(lines.any? { |l| l.start_with?("|") }, "raw markdown leaked:\n#{out.string}")
    assert(lines.all? { |l| Terminal.display_width(l) <= 30 }, "too wide:\n#{out.string}")
    assert_equal 1, lines.map { |l| Terminal.display_width(l) }.uniq.size
    assert_includes out.string, "Mexico,"
  end

  def test_column_widths_shrink_the_widest_first
    assert_equal [10, 10], Terminal::Table.column_widths([10, 30], 20)
    assert_equal [5, 15], Terminal::Table.column_widths([5, 30], 20)
    assert_nil Terminal::Table.column_widths([30, 30], 10)
    assert_equal [4, 6], Terminal::Table.column_widths([4, 6], 99)
  end

  def test_hard_break_splits_long_words_by_width
    assert_equal %w[abcd efgh ij], Terminal.hard_break("abcdefghij", 4)
    assert_equal ["⭐⭐", "⭐"], Terminal.hard_break("⭐⭐⭐", 4)
  end

  def test_wrap_lines_reopens_styling_on_each_line
    bold  = Terminal::Painter.new(enabled: true).call("one two", :bold)
    lines = Terminal.wrap_lines(bold, 3)

    assert_equal 2, lines.size
    assert(lines.all? { |l| l.end_with?("\e[0m") })
    assert lines.last.start_with?("\e[1m")
  end

  # --- ToolReporter --------------------------------------------------------

  def reporter
    Terminal::ToolReporter.new(out: StringIO.new, painter: plain)
  end

  def test_label_handles_namespaced_and_plain_names
    assert_equal "Stock Price", reporter.label("sqa--advisor--tools--stock_price")
    assert_equal "Stock Technical Analysis", reporter.label("stock_technical_analysis")
  end

  def test_args_summary_puts_symbol_first
    assert_equal "HL · range=1y", reporter.args_summary({ range: "1y", symbol: "HL" })
    assert_equal "", reporter.args_summary(nil)
  end

  def test_error_message_detects_failures
    r = reporter
    assert_equal "Too Many Requests",
                 r.error_message("Error fetching stock price for HL: Failed to obtain crumb: Too Many Requests")
    assert_equal "boom", r.error_message('{"error":"boom"}')
    assert_nil r.error_message('{"price":1.0}')
    assert_equal "skipped: Yahoo Finance is rate-limiting requests",
                 r.error_message("Refused: Yahoo Finance is rate-limiting requests (cooling down for 90s more). Do not...")
  end

  def test_report_prints_one_line_and_returns_result
    out  = StringIO.new
    call = Struct.new(:name, :arguments).new("sqa--advisor--tools--stock_price", { "symbol" => "HL" })
    result = Terminal::ToolReporter.new(out: out, painter: plain).report(call) { '{"price":1}' }

    assert_equal '{"price":1}', result
    assert_match(/\A  ⚙ Stock Price · HL … ✓ \d+\.\ds\n\z/, out.string)
  end
end

class TestTerminalImages < Minitest::Test
  Terminal = SQA::Advisor::Terminal

  def stream(images)
    out = StringIO.new
    [Terminal::MarkdownStream.new(out: out, painter: Terminal::Painter.new(enabled: false), width: 80,
                                  images: images), out]
  end

  def test_image_line_is_shown_inline_when_file_exists
    shown = []
    Tempfile.create(["chart", ".png"]) do |file|
      md, out = stream(->(path) { shown << path })
      md.write("Before\n![IBM chart](#{file.path})\nAfter\n").flush

      assert_equal [file.path], shown
      assert_equal "Before\nAfter\n", out.string
    end
  end

  def test_an_image_in_a_quote_or_bullet_is_shown_inline
    shown = []
    Tempfile.create(["chart", ".png"]) do |file|
      md, out = stream(->(path) { shown << path })
      md.write("> ![LUMN 1y price chart](#{file.path})\n- ![LUMN](#{file.path})\n").flush

      assert_equal [file.path, file.path], shown
      assert_equal "", out.string
    end
  end

  def test_text_beside_an_image_is_printed_before_it
    shown = []
    Tempfile.create(["chart", ".png"]) do |file|
      md, out = stream(->(path) { (shown << path) && out.puts("[image]").nil? })
      md.write("Chart: ![IBM](#{file.path}) above\n").flush

      assert_equal "Chart: above\n[image]\n", out.string
    end
  end

  def test_missing_image_file_prints_the_markdown
    md, out = stream(->(_path) { flunk "should not display" })
    md.write("![IBM chart](/no/such/chart.png)\n").flush

    assert_match(%r{/no/such/chart\.png}, out.string)
  end

  def test_failed_display_falls_back_to_text
    Tempfile.create(["chart", ".png"]) do |file|
      md, out = stream(->(_path) { raise SQA::Chart::Error, "imgcat failed" })
      md.write("![IBM chart](#{file.path})\n").flush

      assert_match(/!\[IBM/, out.string)
    end
  end

  def test_inline_image_only_for_iterm_ttys
    tty = Object.new.tap { it.define_singleton_method(:tty?) { true } }

    assert Terminal::InlineImage.supported?(tty, { "TERM_PROGRAM" => "iTerm.app" })
    assert Terminal::InlineImage.supported?(tty, { "LC_TERMINAL" => "iTerm2" })
    refute Terminal::InlineImage.supported?(tty, { "TERM_PROGRAM" => "Apple_Terminal" })
    refute Terminal::InlineImage.supported?(StringIO.new, { "TERM_PROGRAM" => "iTerm.app" })
    assert_nil Terminal::InlineImage.for(StringIO.new)
    assert_respond_to Terminal::InlineImage.for(tty, { "TERM_PROGRAM" => "iTerm.app" }), :call
  end
end
