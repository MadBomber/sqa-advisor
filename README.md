# SQA Advisor

An AI-powered investment advisor that combines Claude (via [RubyLLM](https://github.com/crmne/ruby_llm)) with the [SQA](https://github.com/MadBomber/sqa) technical analysis library and Yahoo Finance data. Ask questions about any stock in plain English and receive a structured Markdown report covering fundamentals, technicals, news sentiment, and a recommendation.

## Features

- **Conversational REPL** — interactive `sqa-advisor` CLI with readline history
- **18 tools** automatically selected and invoked by the LLM:
  - Fundamental data: price, company info, income statement, balance sheet, cash flow, dividends, analyst recommendations, news sentiment
  - Technical analysis: RSI, SMA, EMA, MACD, Bollinger Bands, ATR, Stochastic, OBV, market regime detection, strategy signals, and 52-week range / trailing returns
  - Any of ~130 TA-Lib indicators by name, including candlestick patterns (`Indicator`)
  - Risk metrics via `SQA::RiskManager`: volatility, max drawdown, Sharpe/Sortino/Calmar, VaR/CVaR, beta vs a benchmark, ATR stop (`RiskMetrics`)
  - Strategy backtests with validation via `SQA::Lab` (`StrategyLab`)
  - Price charts (candlesticks or a line, moving averages, volume) drawn by [sqa-chart](../sqa-chart) and shown inline in the report under iTerm2 (`PriceChart`)
  - Interactive HTML technical dashboards from sqa-chart, opened in a browser from a link in the report, or automatically with `--open` (`PriceDashboard`)
  - When Yahoo Finance is rate-limiting: prices from SQA's stored daily bars, company info and dividends from Financial Modeling Prep (with `FMP_API_KEY`)
  - Utilities: currency conversion, calculator, date parsing, Wikipedia, web search
- **Structured 9-section reports** — Company Overview → Technical Analysis → Investment Recommendation
- **Multi-provider LLM support** — defaults to Claude, switchable to OpenAI via env var

## Requirements

- Ruby >= 4.0
- An Anthropic API key (or OpenAI API key)
- The [sqa](https://github.com/MadBomber/sqa) gem (provides TA-Lib bindings)

## Installation

Add to your Gemfile:

```ruby
gem "sqa-advisor"
```

Or install directly:

```bash
gem install sqa-advisor
```

## Configuration

Copy `.env.example` to `.env` and fill in your key:

```bash
cp .env.example .env
```

```dotenv
# Required — defaults to Claude
ANTHROPIC_API_KEY=your_anthropic_key_here

# Alternative: use OpenAI instead
# OPENAI_API_KEY=your_openai_key_here

# Optional: override the default model (default: claude-sonnet-4-6)
# SQA_ADVISOR_MODEL=claude-opus-4-7

# Optional: where PriceChart saves PNGs and PriceDashboard its HTML pages
# (default: a sqa-advisor-charts temp directory)
# SQA_ADVISOR_CHART_DIR=~/Documents/sqa_charts

# Optional: supply Yahoo Finance session credentials if rate-limited
# YF_COOKIE=A1=xxx; A1S=yyy; A3=zzz
# YF_CRUMB=your_crumb_here
```

## Usage

### Interactive CLI

```bash
bundle exec sqa-advisor
```

```
+---------------------------------------------------+
|   SQA Advisor  --  AI Investment Analyst          |
|   Powered by Claude + SQA + Yahoo Finance         |
|   Type 'exit', 'quit', or Ctrl+D to quit         |
|   Type 'reset' to start a new conversation       |
+---------------------------------------------------+

You: analyze AAPL
You: compare MSFT and GOOGL on cash flow
You: what is NVDA's RSI and is it overbought?
You: reset
```

### Preloading a watchlist

The technical, indicator, risk and strategy tools read daily bars from SQA's
local store (`sqa.db`). A ticker the store has never held must be downloaded
first, and that fails when every price source is refusing requests. Preload
the tickers you follow while the sources are answering; after that each one
needs only a small daily update, and the local tools keep working through an
outage:

```bash
sqa-advisor --preload PAAS HL AG SLV
sqa-advisor --preload watchlist.txt     # symbols separated by spaces, commas or newlines; '#' comments
```

Each ticker is tried on FMP (with `FMP_API_KEY`), then Yahoo Finance, then
Alpha Vantage (with `ALPHAVANTAGE_API_KEY`; free keys get ~100 days of
history and 25 requests a day). The exit status is 1 if any ticker failed.

A ticker keeps the source it was first stored from. To replace a short
history (say, 100 days from Alpha Vantage while Yahoo was blocked) with a
full one once Yahoo answers again, add `--refetch`:

```bash
sqa-advisor --preload --refetch PAAS HL AG SLV
```

Each history is downloaded again into a scratch store and replaces the stored
one only if it is longer, so a failed or short refetch never loses bars.

### MCP servers (your own browser, apps and logins)

The advisor can use tools from [MCP](https://modelcontextprotocol.io) servers,
for example [Peekaboo](https://github.com/steipete/Peekaboo), whose browser tool
drives your own Chrome, so the advisor can read sites you are logged in to.
List the servers in `~/.config/sqa-advisor/mcp.yml`:

```yaml
peekaboo:
  command: [peekaboo, mcp, serve, --allow-foreground]
  timeout: 120
  note: macOS screen, app and Chrome automation; the user is logged in to sites in Chrome
```

The banner lists the servers that started (`MCP: peekaboo (27 tools)`); each
server's tools are offered as `<name>_<tool>`. For Peekaboo's browser tool,
enable remote debugging for your Chrome profile at
`chrome://inspect/#remote-debugging` and accept Chrome's prompt the first time
the advisor connects.

**The advisor's MCP tools are unrestricted:** whatever a server can do, the
model can ask it to do -- including clicking and typing in your logged-in
browser. Use `--no-mcp` to start without them, or `--mcp-config PATH` for
another file.

### Programmatic use

```ruby
require "sqa/advisor"

agent = SQA::Advisor::Agent.new                         # defaults to claude-sonnet-4-6
agent = SQA::Advisor::Agent.new(model: "gpt-4o")        # or any RubyLLM-supported model

response = agent.ask("Give me a full analysis of TSLA")
puts response.content   # Markdown report

agent.reset             # start a fresh conversation
```

## Development

```bash
git clone https://github.com/MadBomber/sqa-advisor
cd sqa-advisor
bundle install
asgard test                  # run tests
asgard quality               # every quality gate (tests, RuboCop, Flog, Flay, Reek, ...)
asgard rubocop_fix           # auto-correct style offenses
bin/console                  # interactive console with gem loaded
```

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/MadBomber/sqa-advisor.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
