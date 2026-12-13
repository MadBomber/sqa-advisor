# frozen_string_literal: true

require_relative "../test_helper"

class TestYahooFields < Minitest::Test
  # The mixin's helpers, without a tool around them.
  class Reader
    include SQA::Advisor::Tools::YahooFinance
  end

  def setup
    @reader = Reader.new
  end

  def test_fields_formats_and_drops_nils
    obj   = { "a" => { "raw" => 0.01234, "fmt" => "1.23%" }, "b" => 3.14159, "c" => "plain", "d" => 2.5e9 }
    table = { pct: ["a", :percent], two: ["b", :round_2], four: ["b", :round_4], text: "c",
              big: ["d", :large], gone: ["missing", :round_2] }

    assert_equal({ pct: "1.23%", two: 3.14, four: 3.1416, text: "plain", big: "2.50B" }, @reader.fields(obj, table))
  end

  def test_large_and_date_give_na_for_missing_values
    assert_equal({ big: "N/A", date: "N/A" }, @reader.fields(nil, { big: ["x", :large], date: ["y", :date] }))
  end

  def test_points_are_already_percent
    assert_equal "1.5%", @reader.format_field(1.5, :points)
    assert_equal "2026-01-01", @reader.format_field(1_767_225_600, :date)
  end
end
