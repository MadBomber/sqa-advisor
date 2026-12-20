# frozen_string_literal: true

module SQA
  module Advisor
    module Tools
      # Fundamental valuation with sqa-fv: fair values and financial health
      # scores computed from a company's annual statements (SEC EDGAR by
      # default), each with the assumptions behind it and where they came from.
      #
      # sqa-fv reads the price only from SQA's market store and never
      # downloads one, so this tool refreshes the ticker's bars first (as the
      # other price tools do); a failed refresh leaves the stored price in use.
      class FairValue < RubyLLM::Tool
        include PriceHistory

        NONE    = %w[none no false].freeze
        ALL     = "all"
        LIST    = "list"
        SOURCES = %w[edgar fmp].freeze

        description "Fundamental valuation from the company's annual statements (SEC EDGAR filings by " \
                    "default) using sqa-fv's 18 models: DCF (perpetuity and exit multiple), dividend " \
                    "discount (one and two stage), excess return, earnings power value, Graham Number, " \
                    "Lynch fair value, discounted market cap, CAPM cost of equity, WACC, ROIC, margin " \
                    "history, and the Piotroski F-Score, Altman Z / Z'' and Beneish M-Score. Per-share " \
                    "fair values come with upside and margin of safety against the latest price. Every " \
                    "result names its assumptions and their source (user, data, derived, fallback, " \
                    "default) and says why a model could not run. Use it for the Valuation section and " \
                    "whenever the user asks what a stock is worth or how healthy its finances are."

        param :symbol, desc: "The stock ticker symbol (e.g. AAPL, HL); US SEC filers only with the edgar source"
        param :models,
              desc: "Comma list of model keys, 'all' for every model that fits the company (default), " \
                    "or 'list' for the model keys and what each measures",
              required: false
        param :explain,
              desc: "Model keys whose full worked derivation (formula, inputs, every step) to include, " \
                    "comma separated, or 'all' (default: none; long, so ask only for models you discuss)",
              required: false
        param :assumptions,
              desc: "Assumption overrides, NAME=VALUE comma separated, rates as decimals " \
                    "(e.g. growth=0.06,terminal_growth=0.02,wacc=0.09)",
              required: false
        param :source, desc: "Statement source: edgar (default; needs SEC_USER_AGENT) or fmp (needs FMP_API_KEY)",
                       required: false

        # @return [String] JSON with the data notice and one summary per model
        def execute(symbol:, models: ALL, explain: "none", assumptions: "", source: "edgar")
          return JSON.generate({ models: self.class.model_catalog }) if self.class.list?(models)

          report = Request.parse(symbol:, models:, assumptions:, source:).analyze(self)
          JSON.generate(summarize(report, explain))
        rescue SQA::FV::Error, ArgumentError => e
          "Error valuing #{Request.ticker(symbol)}: #{e.message}"
        rescue StandardError => e
          "Error valuing #{Request.ticker(symbol)}: #{e.class}: #{e.message}"
        end

        # One call's parsed arguments. Parsing comes first, so a bad model
        # name, assumption or source fails before anything is fetched.
        Request = Data.define(:symbol, :source, :models, :overrides) do
          # @return [String] the ticker, upper case, trimmed
          def self.ticker(symbol) = symbol.to_s.upcase.strip

          # @return [Request]
          # @raise [ArgumentError, SQA::FV::UnknownAssumption]
          def self.parse(symbol:, models:, assumptions:, source:)
            new(symbol: ticker(symbol), source: FairValue.statement_source(source),
                models: FairValue.model_keys(models), overrides: FairValue.overrides(assumptions))
          end

          # Fetches the statements through the tool and runs the chosen models.
          #
          # @param tool [#financials] the FairValue tool
          # @return [SQA::FV::Report]
          def analyze(tool) = SQA::FV.analyze(tool.financials(symbol, source), models:, **overrides)
        end

        # @param report [SQA::FV::Report]
        # @param explain [String, nil] the explain argument
        # @return [Hash] the report summary, with the explanations asked for
        def summarize(report, explain)
          self.class.report_summary(report, self.class.explain_keys(explain, report))
        end

        # The company's statements (cached by sqa-fv) with the latest stored price.
        #
        # @param symbol [String]
        # @param source [Symbol] :edgar or :fmp
        # @return [SQA::FV::Financials]
        def financials(symbol, source)
          fresh_price(symbol)
          SQA::FV.financials(symbol, source: source, market: market_store)
        end

        # Brings the stored bars up to date so upside is measured against a
        # current price. A refresh failure is not fatal: sqa-fv then uses the
        # newest stored bar, and its data notice says how old that is.
        #
        # @return [Boolean] true when the refresh succeeded
        def fresh_price(symbol)
          refresh_prices(symbol)
          true
        rescue StandardError
          false
        end

        class << self
          # @param value [String, nil]
          # @return [Boolean] true for 'list'
          def list?(value) = value.to_s.strip.downcase == LIST

          # @return [Array<Hash>] every model's key, category and summary
          def model_catalog
            SQA::FV.models.map do |klass|
              key, category, summary = klass.meta.listing
              { key: key, category: category, summary: summary }
            end
          end

          # @param value [String, Array, nil] "graham_number,piotroski", "all" or nil
          # @return [:all, Array<Symbol>]
          # @raise [SQA::FV::UnknownModel] on a key sqa-fv does not know
          def model_keys(value)
            keys = split(value)
            keys.empty? || keys.first.downcase == ALL ? :all : keys.map { SQA::FV.model(it).meta.key }
          end

          # @param value [String, Array, nil] "dcf_perpetuity", "all" or "none"
          # @param report [SQA::FV::Report]
          # @return [Array<Symbol>] the models to explain, among those that ran
          def explain_keys(value, report)
            keys = split(value)
            return [] if keys.empty? || NONE.include?(keys.first.downcase)

            ran = report.results.map(&:model)
            keys.first.downcase == ALL ? ran : keys.map(&:to_sym) & ran
          end

          # @param text [String, Hash, nil] "growth=0.06,terminal_growth=0.02"
          # @return [Hash{Symbol => Object}] values coerced to each assumption's type
          # @raise [ArgumentError] on a pair without '='
          # @raise [SQA::FV::UnknownAssumption] on a name sqa-fv does not know
          def overrides(text)
            return text.transform_keys(&:to_sym) if text.is_a?(Hash)

            split(text).to_h do |pair|
              name, value = pair.split("=", 2).map(&:strip)
              raise ArgumentError, "assumption '#{pair}' must be NAME=VALUE" if value.to_s.empty?

              [name.to_sym, SQA::FV::Assumptions.coerce(name, value)]
            end
          end

          # @param value [String, Symbol, nil]
          # @return [Symbol]
          # @raise [ArgumentError] on anything but edgar or fmp
          def statement_source(value)
            name = value.to_s.strip.downcase
            name = SOURCES.first if name.empty?
            raise ArgumentError, "unknown source '#{value}'; use #{SOURCES.join(' or ')}" unless SOURCES.include?(name)

            name.to_sym
          end

          # @param report [SQA::FV::Report]
          # @param explain [Array<Symbol>]
          # @return [Hash]
          def report_summary(report, explain = [])
            fin = report.financials
            summary = { symbol: fin.ticker, source: fin.source, sector: fin.sector, industry: fin.industry,
                        data_notice: report.data_notice, results: report.results.map { result_summary(it) } }
            summary[:explanations] = explain.to_h { [it, report[it].explain] } unless explain.empty?
            summary
          end

          # One model's outcome without the step-by-step work.
          #
          # @param result [SQA::FV::Result]
          # @return [Hash]
          def result_summary(result)
            { model: result.model, title: result.title, status: result.status, unit: result.unit,
              value: rounded(result.value), interpretation: result.interpretation,
              **comparison(result.comparison), **details(result) }
          end

          # The table rows, assumptions, missing inputs and warnings a result
          # has; an empty one is left out.
          #
          # @param result [SQA::FV::Result]
          # @return [Hash]
          def details(result)
            { table: table(result), assumptions: result.assumptions.map { assumption(it) },
              missing: result.missing.map(&:name).uniq, warnings: result.warnings }.reject { |_, value| value.empty? }
          end

          # @param result [SQA::FV::Result]
          # @return [Hash] step name => value for a :table result (Margin Analysis), else empty
          def table(result)
            result.unit == :table ? result.steps.to_h { [it.name, rounded(it.value)] } : {}
          end

          # @param cmp [SQA::FV::Comparison, nil]
          # @return [Hash] price, its date, upside and margin of safety (percent); empty without one
          def comparison(cmp)
            return {} unless cmp

            { price: rounded(cmp.price), price_date: cmp.price_date&.iso8601,
              upside_pct: percent(cmp.upside), margin_of_safety_pct: percent(cmp.margin_of_safety) }
          end

          # @param item [SQA::FV::Assumption]
          # @return [Hash] name, value and source, plus why and the clamp when they matter
          def assumption(item)
            hash = { name: item.name, value: rounded(item.value), source: item.source }
            hash[:reason] = item.reason if item.reason
            hash[:clamped_from] = rounded(item.raw) if item.clamped?
            hash
          end

          # @param rate [Numeric, nil] a decimal
          # @return [Float, nil] the rate in percent, two decimals
          def percent(rate) = rate && (rate * 100).round(2)

          # Floats to a readable precision; other values pass through.
          #
          # @param value [Object]
          # @return [Object]
          def rounded(value)
            return value unless value.is_a?(Float)
            return value unless value.finite?

            value.abs >= 100 ? value.round(2) : value.round(4)
          end

          private

          def split(value) = Array(value).flat_map { it.to_s.split(",") }.map(&:strip).reject(&:empty?)
        end
      end
    end
  end
end
