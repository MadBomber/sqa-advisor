# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      class Calculator < RubyLLM::Tool
        description "Evaluate mathematical expressions: arithmetic, percentages, exponentiation, " \
                    "and common math functions (sqrt, log, log10, exp, sin, cos, tan, pi). " \
                    "Use ^ for exponentiation. Example: '(1500 * 1.07^10) - 1500' or 'sqrt(144)'"

        param :expression, desc: "A math expression, e.g. '(1500 * 1.07^10)', 'sqrt(144)', 'log10(1000)'"

        # Known safe function names that map to Math module methods
        FUNC_NAMES_RE = /\b(sqrt|cbrt|exp|log10|log2|log|sin|cos|tan|pi|PI)\b/

        FUNC_SUBS = {
          /\bsqrt\b/ => "Math.sqrt",
          /\bcbrt\b/ => "Math.cbrt",
          /\bexp\b/ => "Math.exp",
          /\blog10\b/ => "Math.log10",
          /\blog2\b/ => "Math.log2",
          /\blog\b/ => "Math.log",
          /\bsin\b/ => "Math.sin",
          /\bcos\b/ => "Math.cos",
          /\btan\b/ => "Math.tan",
          /\bpi\b/i => "Math::PI"
        }.freeze

        # After stripping known function names/constants, only these characters remain
        ALLOWED_CHARS = %r{\A[\d\s+\-*/().]*\z}

        INVALID_CHARS = "Error: Expression contains invalid characters. " \
                        "Allowed: numbers, +, -, *, /, ^, (), " \
                        "and functions: sqrt, log, log10, exp, sin, cos, tan, pi"

        def execute(expression:)
          expr = normalize(expression)
          return INVALID_CHARS unless allowed?(expr)

          result = eval_expr(to_ruby(expr))
          JSON.generate({ expression: expression, result: result, formatted: format_result(result) })
        rescue ZeroDivisionError
          "Error: Division by zero."
        rescue SyntaxError, StandardError => e
          "Error evaluating '#{expression}': #{e.message}"
        end

        # Strips whitespace and thousands separators; ^ becomes **.
        #
        # @param expression [String]
        # @return [String]
        def normalize(expression)
          expression.strip.delete(",").gsub("^", "**")
        end

        # True when only numbers, operators, parentheses and known functions remain.
        #
        # @param expr [String] a normalized expression
        # @return [Boolean]
        def allowed?(expr)
          expr.gsub(FUNC_NAMES_RE, "").gsub(/\be\b/, "").match?(ALLOWED_CHARS)
        end

        # Maps the function names and the constants pi and e onto Math.
        #
        # @param expr [String] a normalized, allowed expression
        # @return [String]
        def to_ruby(expr)
          FUNC_SUBS.reduce(expr) { |text, (pat, rep)| text.gsub(pat, rep) }.gsub(/\be\b/, "Math::E")
        end

        # A whole number without its decimal point, otherwise rounded to 10 places.
        #
        # @param result [Float]
        # @return [String]
        def format_result(result)
          (result % 1).zero? ? result.to_i.to_s : result.round(10).to_s
        end

        private

        # Integers are promoted to floats to prevent silent integer division.
        # The lookbehind excludes digits already in a decimal (1.07) and identifiers (log10);
        # the lookahead rejects a following digit too, so 49.03 cannot backtrack to 4.
        def eval_expr(expr)
          float_expr = expr.gsub(/(?<![.\d\w])(\d+)(?![.\d])/, '\1.0')
          binding.eval(float_expr).to_f # rubocop:disable Security/Eval
        end
      end
    end
  end
end
