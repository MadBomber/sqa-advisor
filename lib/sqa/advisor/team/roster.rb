# frozen_string_literal: true

module SQA
  module Advisor
    class Team
      # One specialist on the team: its robot name, its prompt template
      # (lib/sqa/advisor/prompts/<template>.md), the tools it may call, the
      # line the planner reads about it, whether it also gets the user's
      # MCP servers, and its skills (lib/sqa/advisor/skills/<name>/SKILL.md).
      Member = Data.define(:name, :template, :tools, :summary, :user_mcp, :skills) do
        # @return [String] how the planner's prompt lists this specialist
        def roster_line = "- #{name}: #{summary}"
      end

      # The specialists, in the order their reports reach the writer.
      ROSTER = [
        Member.new(
          name: "data_analyst", template: :data_analyst, user_mcp: true,
          skills: %w[source-evaluation financial-statements business-and-industry macro-context],
          summary: "price (from SQA's market store), company profile, income statement, balance sheet, " \
                   "cash flow, dividends, analyst ratings and targets, news sentiment, short interest, " \
                   "ownership and insider trades, Zen Rating, WallStreetZen fair value, analysts' track records, " \
                   "consensus EPS and revenue forecasts, background and " \
                   "web lookups, currency conversion",
          tools: [Tools::StockPrice, Tools::StockInfo, Tools::IncomeStatement, Tools::BalanceSheet,
                  Tools::CashFlow, Tools::StockDividends, Tools::StockRecommendations, Tools::StockNewsSentiment,
                  Tools::MarketSentiment, Tools::WallStreetZen,
                  Tools::Wikipedia, Tools::WebSearch, Tools::CurrencyConverter, Tools::Calculator, Tools::DateTool]
        ),
        Member.new(
          name: "valuation_analyst", template: :valuation_analyst, user_mcp: false,
          skills: %w[financial-statements quantitative-evidence],
          summary: "fair values (DCF, dividend discount, Graham, Lynch, EPV, ...) and financial health scores " \
                   "(Piotroski, Altman Z, Beneish, ROIC) from SEC filings",
          tools: [Tools::FairValue, Tools::Calculator]
        ),
        Member.new(
          name: "technician", template: :technician, user_mcp: false,
          skills: %w[technical-analysis risk-management],
          summary: "technical indicators, market regime, strategy signals, risk (volatility, drawdown, beta, " \
                   "VaR, stops), price charts and dashboards, a stock's screener fingerprint (the saved " \
                   "screens it matches today)",
          tools: [Tools::StockTechnicalAnalysis, Tools::Indicator, Tools::RiskMetrics, Tools::PriceChart,
                  Tools::PriceDashboard, Tools::ScreenCatalog]
        ),
        Member.new(
          name: "forecaster", template: :forecaster, user_mcp: false,
          skills: %w[quantitative-evidence],
          summary: "crystal-ball projection replaying past years' moves (with its backtest and odds), and " \
                   "backtests of rule-based trading strategies",
          tools: [Tools::CrystalBall, Tools::StrategyLab, Tools::Calculator]
        )
      ].freeze

      # The scout: not one of the specialists the planner picks, but a second
      # stage after them that suggests other stocks to consider, when the
      # plan's alternatives say so. It reads the specialists' reports.
      SCOUT = Member.new(
        name: "scout", template: :scout, user_mcp: false,
        skills: %w[judgment-and-bias quantitative-evidence risk-management],
        summary: "alternative stocks to consider: peers, the same theme, the same technical setup, hedges",
        tools: [Tools::Peers, Tools::ScreenCatalog, Tools::RunScreen, Tools::Correlation, Tools::Holdings,
                Tools::StoreTickers]
      )

      # Every robot that writes a report, in the order the writer reads them.
      REPORTERS = [*ROSTER, SCOUT].freeze

      # Every tool any robot uses.
      TOOLS = REPORTERS.flat_map(&:tools).uniq.freeze

      # @return [Array<String>] the specialists' names
      def self.specialist_names = ROSTER.map(&:name)

      # @return [String] the roster as the planner's prompt lists it
      def self.roster_text = ROSTER.map(&:roster_line).join("\n")
    end
  end
end
