# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
bundle install
bundle exec rake test                         # run all tests
ruby -Ilib:test test/sqa/test_advisor.rb      # run a single test file
bundle exec ruby -Ilib:test test/tools/test_calculator.rb
bin/sqa-advisor                               # launch interactive REPL
```

Environment variables must be set before running (see `.env.example`):
- `ANTHROPIC_API_KEY` or `OPENAI_API_KEY` — required by the CLI
- `SQA_ADVISOR_MODEL` — overrides the default LLM model (`claude-sonnet-4-6`)
- `YF_COOKIE` / `YF_CRUMB` — bypass Yahoo Finance cookie acquisition (rate-limit workaround)

## Architecture

**sqa-advisor** is an agentic investment analysis CLI that wraps Claude (via RubyLLM) with 14 domain tools and produces structured Markdown investment reports.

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
| `lib/sqa/advisor/terminal*.rb` | `Painter` (ANSI, off when not a TTY / `NO_COLOR`), `MarkdownStream` (line-buffered Markdown renderer; tables buffered, then drawn by `Table`, which narrows the widest columns and wraps cells to fit the screen), `ToolReporter` (one `⚙ Name · args … ✓/✗` line per tool call via `Agent#around_tool_call`) |
| `lib/sqa/advisor/failure_guard.rb` | `FailureGuard` + `GuardedTool`: the Agent hands RubyLLM tool *instances* extended with `GuardedTool` (wraps `#call`, so argument validation still runs). No same-args retry of a failed call, 120 s per-source cooldown on rate limits (Yahoo tools share one source), max `SQA_ADVISOR_FAILURE_LIMIT` (6) failures per request. Reset per `Agent#ask`; cooldowns survive resets |
| `lib/sqa/advisor/tools/*.rb` | 14 `RubyLLM::Tool` subclasses; each declares params via `param` and implements `execute` returning a JSON string |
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

In dev bundle mode `Gemfile.local` loads the `sqa` gem from `path: "../sqa"`; the gemspec requires `sqa >= 0.4.0`. It provides the TA-Lib indicators, `SQA::Lab`, and the SQLite market store.

### Price data

Daily price history comes from SQA's market store (`sqa.db` in `SQA_DATA_DIR`), not from a per-call fetch. `StockTechnicalAnalysis` and `StrategyLab` include `Tools::PriceHistory` (`lib/sqa/advisor/tools/price_history.rb`), whose `price_history(symbol, range:)` refreshes the ticker through `SQA::Stock` and then reads the stored rows. A ticker keeps the source it was first stored with; new tickers default to `:yahoo_finance`. So running the agent **writes to `sqa.db`**.

Live quotes, fundamentals, dividends, recommendations and news (`StockPrice`, `StockInfo`, the statement tools, ...) still call Yahoo directly through the `YahooFinance` mixin — the store holds daily bars only.

`test/test_helper.rb` points `SQA.config.data_dir` at a temp directory and sets `lazy_update`, so tests never touch the real database or the network. Stub `price_history` (or `market_store` / `refresh_prices`) in tool tests.
