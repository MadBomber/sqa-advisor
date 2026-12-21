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
- The API key of the model's provider (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY`, ...). robot_lab's config reads them; the advisor never does
- `SQA_ADVISOR_MODEL` (`-m`) — the specialists' and writer's model, `provider/model` or bare; unset means robot_lab's configured model (`~/.config/robot_lab/robot_lab.yml`, `ROBOT_LAB_*`)
- `SQA_ADVISOR_FAST_MODEL` (`--fast-model`) — the planner's and `Helpers` robots' model (default: the team's)
- `SQA_ADVISOR_PROVIDER` (`--provider`) — provider for a bare model; a prefix wins. `ModelSpec` (`model_spec.rb`) only splits names (the prefix is a provider only when RubyLLM has it registered, split on the first slash); routing, keys and calls are robot_lab's. **No provider-specific code in the advisor** (the user's rule): `claude_code` is just a registered provider (its gem is required in `lib/sqa/advisor.rb`). Its tool bridge (ruby_llm-providers-claude_code after 0.0.2; `Gemfile.local` uses the sibling checkout at `../../ruby_llm-providers_project/claude_code`) lends each robot's RubyLLM tools to `claude -p` through a per-call private MCP server in this process, so specialists work on it. The CLI still reads CLAUDE.md/settings from the cwd unless robot_lab/RubyLLM config passes `claude_code_args: ['--setting-sources', '']`
- `YF_COOKIE` / `YF_CRUMB` — bypass Yahoo Finance cookie acquisition (rate-limit workaround)
- `SEC_USER_AGENT` — "Name email" contact the SEC requires; `FairValue` and the statement/info fallbacks need it for EDGAR
- `AV_API_KEY` / `ALPHAVANTAGE_API_KEY`, `APCA_API_KEY_ID` + `APCA_API_SECRET_KEY`, `FMP_API_KEY` — optional fallback sources (see Price data)
- `SQA_ADVISOR_SKILLS` — `off` (or `--no-skills`) builds the robots without their analyst skills, to compare answers
- `SQA_ADVISOR_CHART_DIR` — where `PriceChart` saves PNGs and `PriceDashboard` its HTML pages (default: `sqa-advisor-charts` in the temp dir)

## Architecture

**sqa-advisor** is an investment-analysis CLI run by a [robot_lab](../../robot_lab_project/robot_lab) team with 29 domain tools, producing Markdown reports.

### Core flow

```
bin/sqa-advisor → CLI → Team#ask(input) → robot_lab network:
    planner → data_analyst · valuation_analyst · technician · forecaster (parallel) → scout (when asked) → writer (streams)
```

The planner (fast model, no tools) replies with JSON `{"specialists", "symbols", "briefs"}` (`Team::Plan.parse`; unreadable means everyone, an empty list means the writer answers alone). Each specialist is a regular network step depending on the planner, and passes the result through untouched when the plan does not name it -- not a robot_lab optional task, because SimpleFlow skips a step whose dependencies include an unactivated optional one, and the writer depends on all four. Every robot overrides `call(result)`: in a network robot_lab would hand each robot the previous one's output, so these build their message from `result.context[:run_params][:message]` (the user's words) plus the plan, and store their reply under their name (`Team.record`). Specialists run with `tools: :inherit` (robot_lab's default `:none` sends no tools). A failing specialist stores an error string the writer reports; a failing planner sends everyone. Robots keep their chats across requests; `Team#reset` rebuilds them. **Template parameters:** prompt_manager counts a nil value as a missing required parameter, and robot_lab then builds the robot with *no* system prompt (rendering is put off to a run that passes context, which the advisor's runs never do). So never pass a template a nil or an undeclared parameter: `Team.template_context` gives `mcp_notes` (as a String) to the data analyst only. `test_every_specialist_is_built_with_its_own_prompt` guards this.

### Key files

| File | Role |
|------|------|
| `lib/sqa/advisor/team.rb` | `Team`: builds the robots and network, `ask` (resets StrategyLab's budget and the FailureGuard per request; the block receives the writer's stream via its `on_content`) / `reset`. `Team.use_prompts!` loads `RobotLab.config` *first* (loading it points prompt_manager at robot_lab's own `template_path`) and then sets `PM.prompts_dir` to `lib/sqa/advisor/prompts` |
| `lib/sqa/advisor/team/roster.rb` | `ROSTER` of `Member`s (name, template, tools, planner summary, `user_mcp`) and `Team::TOOLS`, the tool registry. data_analyst: price, profile, statements, dividends, ratings, news, market sentiment (MarketSentiment), WallStreetZen, Wikipedia, web, FX, calculator, dates, plus the user's MCP tools; valuation_analyst: FairValue; technician: StockTechnicalAnalysis, Indicator, RiskMetrics, PriceChart, PriceDashboard, ScreenCatalog (shared with the scout, for fingerprint questions; `TOOLS` is `uniq`); forecaster: CrystalBall, StrategyLab |
| `lib/sqa/advisor/team/plan.rb`, `team/robots.rb` | `Plan` (Data; `alternatives` is `asked`/`consider`/`none`, `scout?` for `asked`, `consider?` for `consider`) and the `Planner` / `Specialist` / `Scout` / `Writer` robot subclasses |
| `lib/sqa/advisor/team/roster.rb` `SCOUT`, `prompts/scout.md` | The scout: a second stage after the specialists (`task :scout, depends_on: specialists`; the writer depends on `:scout`; SimpleFlow merges the parallel group's context, so the scout and writer see every report). It runs when `plan.scout?`, or when `plan.consider?` and `Team::Gate` (`team/gate.rb`, plain code) finds warning signs on up to 3 asked symbols: a bearish saved screen matching today (`Gate::WARNING_SCREENS`), a Zen Rating of sell/strong_sell, or a price at least 25% above WallStreetZen fair value (`fair_value_upside <= -0.2`); unreadable sources give no sign. The reasons go on the plan line and open the scout brief (`Team.warning_text`). It waits up to `Scout::REFRESH_WAIT` (60 s) for a running `StoreRefresh`, and gets `Team.scout_brief` (symbols, request, reports so far). Tools: `Peers` (Finviz peers/ETFs, `in_store` marks), `ScreenCatalog` (saved screens; with a symbol its fingerprint, skipping condition-less ranking screens), `RunScreen` (named or own SQLite condition, `stale: :keep`, at most 25 rows), `Correlation` (sqa's `SQA::Correlation`), `Holdings` (portfolio store), `StoreTickers` (at most 5 new tickers per request, reset in `Team#ask`). `REPORTERS` = `ROSTER` + `SCOUT`, the writer's report order. Only 5 of the 314 stocks in the user's store had a sector in `overview` (2026-12-20), so peers come from Finviz, not the store |
| `lib/sqa/advisor/team/reported_tool.rb` | Extended onto each member's tools after `GuardedTool`: reports each call to the observer with the robot's name |
| `lib/sqa/advisor/prompts/*.md` | robot_lab templates (YAML front matter + ERB): planner, data_analyst, valuation_analyst, technician, forecaster, writer, predictor, sentiment. Each specialist's prompt carries the rules for its own tools; the writer's the report format and reporting rules |
| `lib/sqa/advisor/skills/<name>/SKILL.md`, `team/skills.rb` | Eight analyst skills in AgentSkills format (`name`/`description` front matter, plus `shell: false`/`erb: false` so prompt_manager leaves their `$` and `%` alone), adapted for robots from the user's training manuals (`skills/0N_*.md`, kept as-is; the manuals are not loaded). Each robot gets a fixed list as robot_lab **template skills** (`skills:` on the robot, ids like `:"../skills/<name>/SKILL"` relative to `PROMPTS_DIR`); robot_lab puts their bodies ahead of the robot's own prompt. Lists: `Member#skills` in the roster, `Skills::WRITER` for the writer; the planner has none. Not robot_lab's AgentSkills catalog: that matches by embedding and reads only `~/.prompts/skills`. `--no-skills` / `SQA_ADVISOR_SKILLS=off` for A/B runs |
| `lib/sqa/advisor/helpers.rb` | `Helpers.ask(template, prompt)`: a fresh robot per call for the LLM calls tools make themselves (StockTechnicalAnalysis' prediction, StockNewsSentiment's classifier) on the fast model |
| `lib/sqa/advisor/cli.rb` | The REPL: option parsing, banner, prompt, Ctrl+C/D. Sets `RubyLLM.logger.level` to WARN unless `--debug` (robot_lab's development environment logs at debug). Hides sqa's `warn` output for the whole answer unless `--debug` |
| `lib/sqa/advisor/terminal*.rb` | `Painter` (`link` draws Markdown links as OSC 8 hyperlinks with non-breaking spaces, so they never wrap; `ANSI_PATTERN` counts OSC 8 codes as zero width), `MarkdownStream`, `Table`, `InlineImage`, and `TeamReporter` (subclass of `ToolReporter`): the `▸ plan · ...` line and one whole `⚙ robot · Tool · args ✓/✗` line per call, written under a Mutex when the call ends, since specialists run in parallel |
| `lib/sqa/advisor/failure_guard.rb` | `FailureGuard` + `GuardedTool`: no same-args retry of a failed call, 120 s per-source cooldown on rate limits, max `SQA_ADVISOR_FAILURE_LIMIT` (3) failures per source and 12 overall per request. One guard shared by the whole team, reset per `Team#ask`; cooldowns survive resets |
| `lib/sqa/advisor/mcp_servers.rb` | `McpServers`: the user's MCP servers from `~/.config/sqa-advisor/mcp.yml` (`--mcp-config`, `--no-mcp`), connected with RubyLLM's built-in client; their tools go to the data analyst only, with the servers' notes in its prompt |
| `lib/sqa/advisor/mcp_server.rb` | `McpServer`: `Team::TOOLS` behind one `FailureGuard` over MCP stdio (`sqa-advisor --mcp-server`), hand-rolled JSON-RPC. `McpServer.stdio` reopens fd 1 onto stderr so debug output cannot corrupt the protocol. Sets `Helpers.model` from the fast-model options |
| `lib/sqa/advisor/price_stats.rb`, `risk_stats.rb` | Pure functions over stored daily rows |
| `lib/sqa/advisor/tools/*.rb` | 29 `RubyLLM::Tool` subclasses (plus mixins); each returns a JSON string |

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

### Tool registration

A tool belongs to one specialist: create the file under `tools/` (auto-loaded via glob in `lib/sqa/advisor.rb`), add the class to that member's `tools` in `team/roster.rb` (which makes it part of `Team::TOOLS`), and describe it in that member's prompt template.

### Local gem dependency

In dev bundle mode `Gemfile.local` loads the `sqa` gem from `path: "../sqa"`; the gemspec requires `sqa >= 0.4.0`. It provides the TA-Lib indicators, `SQA::Lab`, and the SQLite market store. `sqa-chart` (`path: "../sqa-chart"`; the gemspec requires `sqa-chart >= 0.1.0`) builds `PriceChart`'s Vega-Lite spec from the same store and renders it with the external `vl-convert` binary; `PriceChart` returns the PNG path, a Markdown image line for the report, and summary numbers (the model cannot see the image); its `indicators` parameter (sqa-chart >= 0.2.0, `SQA::Chart::Indicators::CATALOG`, e.g. `bbands,rsi,macd`, `rsi_21`) adds overlays and panels, and the result then carries each indicator's latest value under `indicators`. The technician is told to chart a fingerprint by taking it with `ScreenCatalog` and passing the indicators its matched screens use. Tests stub its `renderer`, `chart_dir` and `refresh_prices`. `PriceDashboard` writes sqa-chart's `SQA::Chart::Dashboard` HTML page (no `vl-convert` needed; Vega runs in the browser) and returns its path, a `file://` Markdown link, and the dashboard's snapshot figures. It refreshes the stock, its peers and SPY (the beta benchmark); a peer that cannot be fetched is left out. Ranges map to round days (30 a month, 365 a year) so the page labels read "6M"/"1Y". `sqa-advisor --open` calls `PriceDashboard.open_in_browser(true)` (in `CLI#build_agent`), which sets `PriceDashboard.opener`, so each page opens in the browser as it is written; the result's `opened` says whether it was. Both include `Tools::ChartFiles` for `chart_dir` / `chart_file`.

### Fair value (sqa-fv)

`FairValue` (`tools/fair_value.rb`) runs `sqa-fv`'s valuation models and health scores (`SQA::FV.analyze`) and returns a compact summary per model: status, value, interpretation, upside / margin of safety against the price, assumptions with their source, missing inputs and warnings. It leaves out the step-by-step work unless `explain` names the model (that text is long). `models: list` returns the catalog without fetching anything. `assumptions` takes `NAME=VALUE` pairs coerced by `SQA::FV::Assumptions.coerce`. `FairValue::Request.parse` checks the models, assumptions and source before any fetch. Statements come from SEC EDGAR (needs `SEC_USER_AGENT`) or FMP (`source: fmp`), cached by sqa-fv under `~/.cache/sqa-fv`. sqa-fv never downloads prices, so the tool first refreshes the ticker's bars through `PriceHistory#refresh_prices` (a failed refresh is ignored and the stored price used), then passes `market: market_store`. Tests stub `financials` with `test/fixtures/example_co.json` (a copy of sqa-fv's synthetic company). In dev bundle mode `Gemfile.local` loads it from `path: "../sqa-fv"`.

### Price data

Daily price history comes from SQA's market store (`sqa.db` in `SQA_DATA_DIR`), not from a per-call fetch. `StockTechnicalAnalysis`, `StrategyLab`, `RiskMetrics`, `PriceChart`, `PriceDashboard`, `Indicator` and `StockPrice` include `Tools::PriceHistory` (`lib/sqa/advisor/tools/price_history.rb`), whose `price_history(symbol, range:)` refreshes the ticker through `SQA::Stock` and then reads the stored rows. A ticker keeps the source it was first stored with; a ticker with no stored rows counts as new, whatever an earlier failed fetch recorded. New tickers use `:fmp` when `FMP_API_KEY` is set, else `:yahoo_finance`; `SQA::Stock` then tries its `FALLBACK_SOURCES` (Yahoo, then Alpha Vantage) and records whichever source answered. `sqa-advisor --preload SYMBOLS|FILE` (`Preloader`) fills the store ahead of time; with `--refetch` (`mode: :refetch`) it downloads each history again into a scratch store and swaps it in only if longer. So running the agent **writes to `sqa.db`**.

At REPL startup (`CLI#start_session`), `StoreRefresh` (`store_refresh.rb`) runs sqa's `SQA::Refresh` (Alpaca batches over every stored stock) in a background thread, unless `--no-refresh` or `APCA_API_KEY_ID`/`APCA_API_SECRET_KEY` are missing. It opens **its own** `SQA::Store::Market` connection: `Store::Base#transaction` joins any transaction already open on a connection, so sharing `SQA::Store.market` with the tools would mix their writes into the refresh's transactions (WAL and the 5 s busy timeout handle two connections). The thread prints nothing; `CLI#dispatch` shows its `Result` once, before the next answer, and `StoreRefresh#wait(timeout)` is for anything that needs fresh bars (the planned scout robot); `close` kills it at exit. `StoreRefresh.for(options, env)` returns `StoreRefresh::Off` (same calls, does nothing, carries the reason the banner shows) when the refresh is off or the keys are missing. Not started for `--preload` or `--mcp-server`.

Live quotes come from Yahoo through the `YahooFinance` mixin; after a 429 it refuses Yahoo calls for 120 s (`YahooFinance.rate_limited!`). `StockPrice` reads the store first (latest close and its date, `PriceStats`) and adds Yahoo's live quote under `live` when it answers.

The fundamentals and news tools try sources in order through `Tools::SourceChain#first_answer` (`tools/source_chain.rb`): the first source that returns data answers, with `source` naming it and `sources_unavailable` the ones passed over; when all fail the result is one `Error fetching ...` string naming every source. A source fails by raising (missing key, HTTP error, rate limit, or no rows, via `SourceChain.present!`). The chains:

| Tool | Order |
|------|-------|
| IncomeStatement, BalanceSheet, CashFlow | Yahoo → SEC EDGAR → Alpha Vantage → FMP (`StatementSources`) |
| StockInfo, StockDividends | Yahoo → Finviz → Alpha Vantage → FMP (`FmpFallback`) → SEC EDGAR (figures computed from the latest statements) |
| StockRecommendations | Yahoo → Finviz (Recom score, target, rating changes) → Alpha Vantage OVERVIEW (current counts and mean target only) |
| StockNewsSentiment | Yahoo → Alpaca news (`AlpacaNews`, Benzinga) → Finviz → Alpha Vantage NEWS_SENTIMENT |

EDGAR and FMP statements come through sqa-fv (`SQA::FV::Sources.statements(source).fetch`) as canonical `Period`s, cached under `~/.cache/sqa-fv`, so one fetch serves the three statement tools and `FairValue`. sqa-fv keeps outflows positive; `CashFlow#period_values` / `#av_values` show them negative as Yahoo does. `AlphaVantageSource` (`tools/alpha_vantage_source.rb`) memoizes every answer for the process (free key: 25 a day, 1 a second), retries once on "spread out your requests", closes one function on "premium endpoint", closes the source for an hour on the daily limit, and **redacts the API key** that the daily-limit message quotes. Live check 2026-12-20: this account's key got "premium endpoint" for OVERVIEW and NEWS_SENTIMENT, though that may have been the spent daily quota talking. Finviz comes through sqa's `SQA::Finviz` (a scraper of the public quote page, cached an hour per ticker; see sqa's CLAUDE.md) via the `FinvizSource` mixin, whose `FinvizSource.figures` drops Finviz's "-" values; free APIs go before it, quota-limited ones after. `MarketSentiment` (`tools/market_sentiment.rb`) is Finviz-only: short interest, ownership, insider trades, earnings date, peers. `test/test_helper.rb` prepends `NoFinvizInTests` onto `SQA::Finviz` so no test reaches finviz.com; tests stub `finviz_quote` with a hand-built `SQA::Finviz::Quote` (`test/tools/test_market_sentiment.rb`). `WallStreetZen` (`tools/wall_street_zen.rb`) reads sqa's `SQA::WallStreetZen` (page props, cached an hour per page) for the sections `rating`, `analysts`, `forecast` (default) and `ownership`; `analysts` also reads the track record of up to 5 named analysts behind the newest ratings (one analyst page each, a second apart, so about 6 s cold). The props-to-report work is in `Tools::ZenReport` (pure functions); tests stub `zen_page` and `zen_analyst` with hand-built normalized props (`test/tools/test_wall_street_zen.rb`) and `test_helper.rb` prepends `NoWallStreetZenInTests` onto `SQA::WallStreetZen`. `GuardedTool.source_for` gives a `SourceChain` tool its own source name, so a Yahoo outage does not close it with the Yahoo-only tools. `test/test_helper.rb` deletes the fallback keys from `ENV` so no test reaches those services; tests stub `financials`, `av_overview`, `av_annual_reports`, `alpaca_headlines` and `fmp_company` on the tool instance.

`Indicator` builds its catalog by reflecting on `SQA::TAI`'s method signatures: any indicator whose positional inputs are open/high/low/close/volume series is runnable (131 of 134; `beta`, `correl`, `mavp` need two series). Multi-output names come from `Indicator::OUTPUTS`. The CLI hides `sqa`'s `Kernel#warn` output during tool runs unless `--debug`.

`test/test_helper.rb` points `SQA.config.data_dir` at a temp directory and sets `lazy_update`, so tests never touch the real database or the network. Stub `price_history` (or `market_store` / `refresh_prices`) in tool tests.

### Crystal ball (sqa-cb)

`CrystalBall` (`tools/crystal_ball.rb`) runs `SQA::CB.forecast(ticker, market: market_store, days:, mode:, years:)` after `fresh_price`, and returns a summary: the shrunk projection (end close, change, 80% range, checkpoints at days 5, 10 and the last), the backtest (direction hit rate, skill against no change, range held, typical miss) and the Bayesian outlook, with a caveat that it is a replay, not a forecast. `Gemfile.local` loads `sqa-cb` and `sqa-bi` from sibling paths.
