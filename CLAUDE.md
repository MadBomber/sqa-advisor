# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
bundle install
asgard test                                   # run all tests (bundle exec minitest)
ruby -Ilib:test test/sqa/test_advisor.rb      # run a single test file
bundle exec ruby -Ilib:test test/tools/test_calculator.rb
bin/sqa-advisor                               # launch interactive REPL
```

Environment variables must be set before running (see `.env.example`):
- `ANTHROPIC_API_KEY` or `OPENAI_API_KEY` — required by the CLI
- `SQA_ADVISOR_MODEL` — overrides the default LLM model (`claude-sonnet-4-6`)
- `YF_COOKIE` / `YF_CRUMB` — bypass Yahoo Finance cookie acquisition (rate-limit workaround)
- `SQA_ADVISOR_CHART_DIR` — where `PriceChart` saves PNGs and `PriceDashboard` its HTML pages (default: `sqa-advisor-charts` in the temp dir)

## Architecture

**sqa-advisor** is an agentic investment analysis CLI that wraps Claude (via RubyLLM) with 19 domain tools and produces structured Markdown investment reports.

### Core flow

```
bin/sqa-advisor  →  Agent#ask(input)  →  RubyLLM chat  →  Tool calls  →  LLM synthesis  →  Markdown report
```

### Key files

| File | Role |
|------|------|
| `lib/sqa/advisor/agent.rb` | Instantiates the RubyLLM chat session, binds all tools, exposes `ask` / `reset` |
| `lib/sqa/advisor/prompts.rb` | `SYSTEM_PROMPT` (analyst persona + 9-step report format) and `HUMAN_PREFIX` (injected before every user message) |
| `lib/sqa/advisor/cli.rb` | The REPL behind `bin/sqa-advisor`: option parsing, banner, prompt, Ctrl+C/D handling; hides sqa's `debug_me` log unless `--debug` |
| `lib/sqa/advisor/terminal*.rb` | `Painter` (ANSI, off when not a TTY / `NO_COLOR`), `MarkdownStream` (line-buffered Markdown renderer; tables buffered, then drawn by `Table`, which narrows the widest columns and wraps cells to fit the screen), `ToolReporter` (one `⚙ Name · args … ✓/✗` line per tool call via `Agent#around_tool_call`), `InlineImage` (on an iTerm2 TTY, `MarkdownStream` draws a lone `![alt](file.png)` line as the image via `imgcat`; otherwise it prints as text) |
| `lib/sqa/advisor/failure_guard.rb` | `FailureGuard` + `GuardedTool`: the Agent hands RubyLLM tool *instances* extended with `GuardedTool` (wraps `#call`, so argument validation still runs). No same-args retry of a failed call, 120 s per-source cooldown on rate limits (Yahoo tools share one source), max `SQA_ADVISOR_FAILURE_LIMIT` (3) failures per source and 12 overall per request, so a dead source cannot block tools on other sources. Reset per `Agent#ask`; cooldowns survive resets |
| `lib/sqa/advisor/mcp_servers.rb` | `McpServers`: MCP servers from `~/.config/sqa-advisor/mcp.yml` (`SQA_ADVISOR_MCP_CONFIG`, `--mcp-config`, `--no-mcp`), connected with RubyLLM's built-in client (`RubyLLM.mcp`, ruby_llm >= 2.2.3; not the `ruby_llm-mcp` gem). Their tools (`<server>_<tool>`) join `Agent::TOOLS` through `GuardedTool.wrap(..., source: "<server> (MCP)")`, unrestricted; server notes go into the system prompt. The CLI starts them before the banner and closes them on exit |
| `lib/sqa/advisor/price_stats.rb`, `risk_stats.rb` | Pure functions over stored daily rows: quote-style stats (52-week range, average volume, trailing returns) and risk stats (`SQA::RiskManager` drawdown/Sharpe/Sortino/Calmar/VaR, beta, ATR stop) |
| `lib/sqa/advisor/tools/*.rb` | 19 `RubyLLM::Tool` subclasses (plus the `YahooFinance`, `PriceHistory`, `ChartFiles` and `FmpFallback` mixins); each declares params via `param` and implements `execute` returning a JSON string |
| `lib/sqa/advisor/tools/yahoo_finance.rb` | Shared mixin included by financial tools — handles Yahoo Finance cookie/crumb acquisition with module-level Mutex cache (30-min TTL) |

### Tool pattern

Every tool follows this structure:

```ruby
class MyTool < RubyLLM::Tool
  description "What this tool does"
  param :symbol, desc: "Ticker symbol"

  def execute(symbol:)
    # ... fetch/compute ...
    JSON.generate({ key: value })
  end
end
```

Tools always return a JSON string. All exceptions are rescued and returned as an error string so the agent can continue with partial data.

### Agent registration

`Agent::TOOLS` is an explicit array of tool classes. Adding a new tool requires both creating the file under `tools/` (auto-loaded via glob in `lib/sqa/advisor.rb`) **and** adding the class to `Agent::TOOLS`.

### Local gem dependency

In dev bundle mode `Gemfile.local` loads the `sqa` gem from `path: "../sqa"`; the gemspec requires `sqa >= 0.4.0`. It provides the TA-Lib indicators, `SQA::Lab`, and the SQLite market store. `sqa-chart` (`path: "../sqa-chart"`; the gemspec requires `sqa-chart >= 0.1.0`) builds `PriceChart`'s Vega-Lite spec from the same store and renders it with the external `vl-convert` binary; `PriceChart` returns the PNG path, a Markdown image line for the report, and summary numbers (the model cannot see the image). Tests stub its `renderer`, `chart_dir` and `refresh_prices`. `PriceDashboard` writes sqa-chart's `SQA::Chart::Dashboard` HTML page (no `vl-convert` needed; Vega runs in the browser) and returns its path, a `file://` Markdown link, and the dashboard's snapshot figures. It refreshes the stock, its peers and SPY (the beta benchmark); a peer that cannot be fetched is left out. Ranges map to round days (30 a month, 365 a year) so the page labels read "6M"/"1Y". `sqa-advisor --open` calls `PriceDashboard.open_in_browser(true)` (in `CLI#build_agent`), which sets `PriceDashboard.opener`, so each page opens in the browser as it is written; the result's `opened` says whether it was. Both include `Tools::ChartFiles` for `chart_dir` / `chart_file`.

### Price data

Daily price history comes from SQA's market store (`sqa.db` in `SQA_DATA_DIR`), not from a per-call fetch. `StockTechnicalAnalysis`, `StrategyLab`, `RiskMetrics`, `PriceChart`, `PriceDashboard`, `Indicator` and `StockPrice` (fallback only) include `Tools::PriceHistory` (`lib/sqa/advisor/tools/price_history.rb`), whose `price_history(symbol, range:)` refreshes the ticker through `SQA::Stock` and then reads the stored rows. A ticker keeps the source it was first stored with; a ticker with no stored rows counts as new, whatever an earlier failed fetch recorded. New tickers use `:fmp` when `FMP_API_KEY` is set, else `:yahoo_finance`; `SQA::Stock` then tries its `FALLBACK_SOURCES` (Yahoo, then Alpha Vantage) and records whichever source answered. `sqa-advisor --preload SYMBOLS|FILE` (`Preloader`) fills the store ahead of time; with `--refetch` (`mode: :refetch`) it downloads each history again into a scratch store and swaps it in only if longer. So running the agent **writes to `sqa.db`**.

Live quotes, fundamentals, dividends, recommendations and news (`StockPrice`, `StockInfo`, the statement tools, ...) call Yahoo directly through the `YahooFinance` mixin. After a 429 the mixin refuses Yahoo calls for 120 s (`YahooFinance.rate_limited!`). Fallbacks: `StockPrice` rebuilds its quote from stored bars (`PriceStats`); `StockInfo` and `StockDividends` use `SQA::FMP` via `FmpFallback` when `FMP_API_KEY` is set. Tools with a fallback define `self.failure_source`, so `FailureGuard` does not close them along with the Yahoo-only tools. The statement, recommendation and news tools have no fallback.

`Indicator` builds its catalog by reflecting on `SQA::TAI`'s method signatures: any indicator whose positional inputs are open/high/low/close/volume series is runnable (131 of 134; `beta`, `correl`, `mavp` need two series). Multi-output names come from `Indicator::OUTPUTS`. The CLI hides `sqa`'s `Kernel#warn` output during tool runs unless `--debug`.

`test/test_helper.rb` points `SQA.config.data_dir` at a temp directory and sets `lazy_update`, so tests never touch the real database or the network. Stub `price_history` (or `market_store` / `refresh_prices`) in tool tests.
