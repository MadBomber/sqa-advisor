# SQA Advisor

An AI-powered investment advisor: a team of [robot_lab](https://github.com/MadBomber/robot_lab) robots, on any model [RubyLLM](https://github.com/crmne/ruby_llm) can reach, working with the [SQA](https://github.com/MadBomber/sqa) technical analysis library and Yahoo Finance data. Ask questions about any stock in plain English and receive a structured Markdown report covering fundamentals, technicals, news sentiment, and a recommendation.

## Features

- **Conversational REPL** — interactive `sqa-advisor` CLI with readline history
- **A robot team** — a planner picks the specialists a request needs (data analyst, valuation analyst, technician, forecaster), they work in parallel with their own tools, a scout suggests other stocks to consider when asked, and a writer composes the answer
- **29 tools**, each owned by one robot:
  - Fundamental data: price, company info, income statement, balance sheet, cash flow, dividends, analyst recommendations, news sentiment, short interest / ownership / insider trades (`MarketSentiment`, from Finviz)
  - WallStreetZen's view (`WallStreetZen`): Zen Rating and fair value, analyst consensus with the newest ratings and each analyst's track record (rank, win rate, average return), consensus EPS and revenue forecasts, top shareholders
  - Technical analysis: RSI, SMA, EMA, MACD, Bollinger Bands, ATR, Stochastic, OBV, market regime detection, strategy signals, and 52-week range / trailing returns
  - Any of ~130 TA-Lib indicators by name, including candlestick patterns (`Indicator`)
  - Risk metrics via `SQA::RiskManager`: volatility, max drawdown, Sharpe/Sortino/Calmar, VaR/CVaR, beta vs a benchmark, ATR stop (`RiskMetrics`)
  - Strategy backtests with validation via `SQA::Lab` (`StrategyLab`)
  - A crystal-ball projection by [sqa-cb](../sqa-cb): the moves the stock made around the same date in past years, replayed forward, shrunk by its own backtest, with an 80% range and Bayesian odds (`CrystalBall`)
  - Fair values and financial health scores from SEC EDGAR statements by [sqa-fv](../sqa-fv): DCF, dividend discount, excess return, EPV, Graham Number, Lynch, CAPM, WACC, ROIC, Piotroski, Altman Z, Beneish, each with its assumptions and their source (`FairValue`; needs `SEC_USER_AGENT`)
  - Price charts (candlesticks or a line, moving averages, volume, and indicators such as Bollinger Bands, RSI, MACD, Stochastic, ADX or Aroon in panels below the price) drawn by [sqa-chart](../sqa-chart) and shown inline in the report under iTerm2 (`PriceChart`)
  - Interactive HTML technical dashboards from sqa-chart, opened in a browser from a link in the report, or automatically with `--open` (`PriceDashboard`)
  - Prices from SQA's market store (the latest stored close and its date), with Yahoo's live quote added when it answers
  - Company info, financial statements, dividends, analyst ratings and news from Yahoo Finance, falling back on their own to Finviz's quote page (no key), SEC EDGAR filings (`SEC_USER_AGENT`), Alpaca news (`APCA_API_KEY_ID` + `APCA_API_SECRET_KEY`), Alpha Vantage (`AV_API_KEY`) and Financial Modeling Prep (`FMP_API_KEY`); each answer names the source that answered
  - Utilities: currency conversion, calculator, date parsing, Wikipedia, web search
  - The scout's: Finviz peers and the ETFs holding a stock (`Peers`), the saved stock screens and which ones a stock matches today (`ScreenCatalog`), screens run across the market store (`RunScreen`), correlation of daily returns with every stored stock (`Correlation`), your portfolios (`Holdings`), and downloads of up to 5 new tickers per request (`StoreTickers`)
- **Structured reports** — Company Overview → Fair Value → Technical Analysis → Projection → Investment Recommendation
- **Any provider** — robot_lab routes each robot to its model's provider (Anthropic, OpenAI, OpenRouter, Ollama, ...)

## Requirements

- Ruby >= 4.0
- An API key for the provider of the model you choose (robot_lab reads `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY`, ...)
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
# The key for your model's provider (robot_lab reads it)
ANTHROPIC_API_KEY=your_anthropic_key_here
# OPENAI_API_KEY=your_openai_key_here

# Optional: the team's model and the planner's (default: robot_lab's configured model)
# SQA_ADVISOR_MODEL=anthropic/claude-sonnet-4-6
# SQA_ADVISOR_FAST_MODEL=anthropic/claude-haiku-4-5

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
╭────────────────────────────────────────────────────────────────────────────────╮
│ SQA Advisor  ·  AI Investment Analyst                                          │
│ Model: anthropic/claude-sonnet-4-6  ·  fast: anthropic/claude-haiku-4-5        │
│ Team: planner → data_analyst, valuation_analyst, technician, forecaster → scout → writer │
│ Commands: reset · exit   (Ctrl+C stops an answer, Ctrl+D quits)                │
╰────────────────────────────────────────────────────────────────────────────────╯

You ▸ What does the crystal ball project for HL over the next 21 trading days?

Advisor ▸
  ▸ plan · forecaster
  ⚙ forecaster · Crystal Ball · HL · days=21 ✓ 1.1s
...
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

### Refreshing the store at startup

When the interactive advisor starts, it brings every stock already in
`sqa.db` up to date in a background thread (`SQA::Refresh`: Alpaca, up to
100 tickers a request). Stocks that already have the last completed trading
session are skipped. The prompt comes up at once, the banner's "Market store"
line says what is happening, and a line before your next answer says how the
refresh ended. It needs `APCA_API_KEY_ID` and `APCA_API_SECRET_KEY`; without
them the store is left as it is. `--no-refresh` turns it off. A refresh still
going when you quit is stopped, keeping whole batches only.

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

### Choosing the models

`-m` / `SQA_ADVISOR_MODEL` names the model of the specialists and the writer;
`--fast-model` / `SQA_ADVISOR_FAST_MODEL` the planner's and the tools' own
helper robots' (default: the same model). Each takes `provider/model`
(`anthropic/claude-sonnet-4-6`, `openai/gpt-4.1`,
`openrouter/anthropic/claude-haiku-4.5`) or a bare model with `--provider` /
`SQA_ADVISOR_PROVIDER`. The prefix counts as a provider only when RubyLLM has
one of that name, and only the first slash splits. With no model the team
runs on robot_lab's configured model (`~/.config/robot_lab/robot_lab.yml`,
`ROBOT_LAB_*`). The advisor only splits the name; robot_lab and RubyLLM pick
the provider, read its key and make the calls.

### The team

Every request runs one robot_lab network:

```
planner  →  data_analyst · valuation_analyst · technician · forecaster  →  scout  →  writer
            (in parallel; only those the planner names do any work)       (when asked)
```

The planner (no tools) names the specialists the request needs, with a brief
for each; a greeting needs none. Each specialist has only its own tools and
writes a report; the `⚙` lines name the robot that called each tool. When
you ask for other stocks to consider ("what else should I look at besides
NVDA?", "anything like AMD but cheaper?", "how would I hedge this?"), the
scout reads those reports and looks for alternatives of four kinds: peers,
the same theme through another stock or ETF, stocks in the same technical
setup (the saved screens the stock matches today, run across the store), and
hedges (the stocks whose returns moved least with it). It checks every idea
with a tool, ranks down candidates that move with what you already hold, and
may add up to 5 new tickers to the store per request. On an investment
opinion you did not ask alternatives for ("should I buy AMD?"), the scout
steps in only when a plain-code check finds warning signs on the stock: a
bearish saved screen matching today (death cross, strong downtrend,
overbought, ...), a Zen Rating of sell or strong sell, or a price 25% or
more above WallStreetZen fair value. The plan line says which signs it
found, and the scout then keeps to at most 3 candidates that avoid them. The
writer (no tools) answers from the reports and streams the answer. Every
robot keeps its chat across requests, so follow-ups have their context;
`reset` starts over. The prompts are robot_lab templates in
`lib/sqa/advisor/prompts/`.

The `claude_code` provider runs the robots on the Claude Code CLI's login, no
API key needed (`-m claude_code/sonnet`). Its tools work through
[ruby_llm-providers-claude_code](https://github.com/madbomber/ruby_llm-providers-claude_code)'s
tool bridge (unreleased, after 0.0.2): each specialist's run serves that
robot's tools to `claude -p` from a private MCP server inside the advisor's
process, so the tool guards and `⚙` lines work as on any other provider, and
parallel specialists never reach each other's tools.

### Serving the tools over MCP

`sqa-advisor --mcp-server` serves all 29 tools over MCP stdio, for any MCP
client (Claude Code, Claude Desktop, ...).

### Programmatic use

```ruby
require "sqa/advisor"

spec = SQA::Advisor::ModelSpec.parse("openrouter/anthropic/claude-haiku-4.5")
team = SQA::Advisor::Team.new(model: spec)        # or Team.new for robot_lab's default model

puts team.ask("Give me a full analysis of TSLA")  # Markdown answer; a block receives the stream
team.reset                                        # start a fresh conversation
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
