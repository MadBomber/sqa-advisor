## [Unreleased]

## [0.3.0] - 2026-12-21
- `PriceChart` can also draw Donchian channels, linear regression and its
  slope (`donchian`, `linearreg`, `linearreg_slope`), the indicators behind
  the `twenty_day_breakout` and `rising_regression` screens.
- `PriceChart` draws indicators: its `indicators` parameter (e.g.
  `bbands,rsi,macd`) adds Bollinger Bands, EMA, KAMA or Parabolic SAR over the
  price and RSI, MACD, Stochastic, ADX, ATR, OBV, CCI, Williams %R, MFI or
  Aroon panels below it (sqa-chart 0.2.0), and its result gives each
  indicator's latest value. Asked for a chart of a stock's screener
  fingerprint, the technician charts the indicators its matched screens use.
  Requires `sqa-chart >= 0.2.0`.
- Links in answers are clickable terminal hyperlinks (Cmd-click in iTerm2)
  showing only their text, which never wraps, so a long dashboard path no
  longer breaks across lines. With color off they print as `text (url)`.
- The technician can read a stock's screener fingerprint (`ScreenCatalog`)
  and reports real screen names. A chart request now means the PNG chart in
  the terminal; the dashboard only when the user asks for one. The writer no
  longer narrates its work or claims a dashboard opened when it did not.
- Tables are easier to read: a cell holding only a dash is drawn empty, and a
  lone small checkmark is drawn as ✅. An alignment row with short dashes
  (`:-:`) is no longer drawn as a row of the table. The writer is told the
  same: empty cells, ✅ for yes.
- A chart image line now shows as the image (imgcat) wherever the report puts
  it: in a quote, on a bullet or after other text. Before, only a line
  holding nothing but the image was shown, so a quoted chart printed as its
  Markdown. The writer and technician are told to keep the line plain.
- A scout robot suggests other stocks to consider, when the user asks for
  them ("what else should I look at besides NVDA?"). It runs after the
  specialists, reads their reports, and looks for four kinds of
  alternative: peers, the same theme through another stock or ETF, stocks
  in the same technical setup, and hedges. Every candidate comes from a
  tool, and candidates that move with the user's holdings rank lower. The
  planner's JSON gains `alternatives` (`asked`, `consider`, `none`); on
  `consider` (an investment opinion) the scout runs only when `Team::Gate`
  finds warning signs on a stock asked about: a bearish saved screen
  matching today, a Zen Rating of sell or strong sell, or a price at least
  25% above WallStreetZen fair value. The plan line names them. The writer adds "Alternatives to
  Consider". Six new tools, all the scout's:
  - `Peers`: Finviz's sector, industry, peer list and the ETFs holding a
    stock, each marked with whether the market store has its prices.
  - `ScreenCatalog`: the saved screens (sqa's `screens.yml`); with a
    symbol, the ones it matches on its latest bar (its fingerprint).
  - `RunScreen`: a saved screen, or the model's own SQLite condition over
    prices and TA-Lib indicators, across the market store.
  - `Correlation`: correlation of daily returns with every stored stock
    (least and most correlated) or with named tickers.
  - `Holdings`: the user's portfolios from SQA's portfolio store.
  - `StoreTickers`: downloads tickers the store lacks, at most 5 new ones
    per request.
- At startup the interactive advisor brings every stock in the market store
  up to date in a background thread (`StoreRefresh`, running sqa's
  `SQA::Refresh` over its own connection to `sqa.db`), so screens across the
  whole store see the latest bars. Needs Alpaca's keys; `--no-refresh` turns
  it off. The banner's "Market store" line says what is happening, and the
  result is shown once, before the next answer.
- Analyst skills: eight AgentSkills-format skills
  (`lib/sqa/advisor/skills/<name>/SKILL.md`) adapted from the training
  manuals beside them, given to the robots as robot_lab template skills
  (each robot's list is fixed: `Member#skills`, `Team::Skills::WRITER`).
  `--no-skills` or `SQA_ADVISOR_SKILLS=off` runs without them, to compare
  answers; the banner shows which.
- Fix: the four specialists were built with no system prompt. Every one
  was passed `mcp_notes: nil`, which prompt_manager counts as a missing
  required parameter, so rendering was put off to a run that never
  passed context. Only the data analyst now gets `mcp_notes`, as a String.
- Fundamentals and news no longer depend on Yahoo Finance alone. Each tool
  tries its sources in order (`Tools::SourceChain`) and names the one that
  answered (`source`) and those passed over (`sources_unavailable`):
  - IncomeStatement, BalanceSheet, CashFlow: Yahoo, SEC EDGAR (through
    sqa-fv, cached), Alpha Vantage, FMP.
  - StockInfo, StockDividends: Yahoo, Finviz, Alpha Vantage, FMP, SEC EDGAR.
  - StockRecommendations: Yahoo, Finviz (consensus score, mean target,
    rating changes), Alpha Vantage.
  - StockNewsSentiment: Yahoo, Alpaca (Benzinga), Finviz, Alpha Vantage.
  These tools count their own failures in `FailureGuard`, so a Yahoo
  rate limit no longer closes them. Alpha Vantage answers are memoized,
  paced, and redacted (its daily-limit message quotes the API key).
- New `WallStreetZen` tool (data analyst), through `SQA::WallStreetZen`
  (needs the sqa release that adds it): the Zen Rating as a recommendation
  (strong_buy through strong_sell) with its component grades, WallStreetZen's fair value and the upside to it, valuation
  ratios against industry and market, the analyst consensus and the
  newest ratings with firm, analyst and price target, the track record
  (rank among ~5,600, win rate, average return, Sharpe) of up to five
  analysts behind them, consensus EPS and revenue forecasts, and the
  largest shareholders. `sections` picks rating, analysts, forecast
  (default) and ownership.
- New `MarketSentiment` tool (data analyst): short interest, float,
  insider and institutional ownership and their change, recent insider
  transactions with SEC links, next earnings date, peers and ETFs holding
  the stock, from Finviz through `SQA::Finviz` (needs the sqa release
  that adds it).

## [0.2.1] - 2026-12-13
- Require `sqa >= 0.0.39`, the first released `sqa` with the SQLite market
  store and `SQA::Lab` (the earlier `>= 0.4.0` floor named a version that
  was never released).
- New `PriceDashboard` tool writes sqa-chart's interactive HTML technical
  dashboard (candles, indicators, volume profile, oscillators, peer
  performance, drawdown, return heatmap, snapshot grid) for a stock over
  a range, with optional comparison peers (default SPY), to
  `SQA_ADVISOR_CHART_DIR`. It returns a `file://` Markdown link for the
  report plus the snapshot figures, since the model cannot see the page.
  Needs a browser with network access; no `vl-convert`. Start with
  `sqa-advisor --open` (`-o`) to have each dashboard open in the browser
  as soon as it is written.
- Require `sqa-chart >= 0.1.0`, the first released version (adds
  `SQA::Chart::Dashboard`).
- New `PriceChart` tool draws a candlestick (or line) chart with moving
  averages and volume from the market store, via the new `sqa-chart` gem,
  and saves it as a PNG (`SQA_ADVISOR_CHART_DIR`, default a temp dir). It
  returns a Markdown image line for the report plus the window's key
  numbers, since the model cannot see the image. In iTerm2 the CLI draws
  a lone `![...](file.png)` line in the answer as the image itself
  (`Terminal::InlineImage`); elsewhere it prints as text. Needs
  `vl-convert` on `PATH`.
- MCP servers: tools from the servers listed in
  `~/.config/sqa-advisor/mcp.yml` join the
  advisor's own, named `<server>_<tool>`, with no restrictions. Built for
  Peekaboo, whose browser tool reads sites in the user's logged-in Chrome.
  Uses RubyLLM's built-in MCP client, so `ruby_llm >= 2.2.3` is required.
  New `--mcp-config PATH` and `--no-mcp` options; the banner names the
  servers that started.
- `--preload --refetch` downloads each ticker's whole history again,
  starting from the new-ticker source, and replaces the stored history
  only if the new one is longer -- e.g. to swap 100 Alpha Vantage days
  for Yahoo's full history once Yahoo answers again.
- New `sqa-advisor --preload SYMBOLS|FILE ...` stores daily bars for a
  watchlist ahead of time, one status line per ticker, so the local tools
  work later even if every price source is refusing requests.
- `FailureGuard` now limits failures per source (3) with a backstop of 12
  per request; a Yahoo outage no longer blocks Wikipedia or web search.
- A ticker with a stored record but no price rows is treated as new, so a
  failed earlier fetch no longer pins it to that source.
- The system prompt no longer lets the model promise a rate limit will end
  in two minutes; it suggests `--preload` instead.
- New `RiskMetrics` tool (`SQA::RiskManager` over stored bars): total and
  annualized return, volatility, max drawdown with dates, Sharpe/Sortino/
  Calmar, 1-day 95% VaR/CVaR, beta and correlation vs a benchmark (SPY by
  default), and a 2x ATR(14) stop level.
- New `Indicator` tool: any of 131 TA-Lib indicators from `sqa-tai` by name,
  with options (e.g. `{"period": 20}`), dated latest values, named
  multi-output series, and recent hits for candlestick patterns; `list`
  shows every indicator and its options.
- `StockPrice` falls back to a quote computed from SQA's stored daily bars
  (last close, day change, 52-week high/low with dates and distance,
  3-month average volume, 1m/3m/6m/YTD/1y returns) when Yahoo fails.
- `StockTechnicalAnalysis` adds the same `price_statistics`, always over at
  least a year of bars, whatever analysis range is requested.
- `StockInfo` and `StockDividends` fall back to Financial Modeling Prep
  (`SQA::FMP`) when Yahoo fails and `FMP_API_KEY` is set.
- New tickers are fetched from FMP first when `FMP_API_KEY` is set (Yahoo
  as `SQA::Stock`'s own fallback), instead of Yahoo with no alternative.
- After a Yahoo 429 the Yahoo mixin refuses calls for 120 s, so tools with
  a fallback switch to it immediately; those tools are no longer closed by
  `FailureGuard` together with the Yahoo-only tools.
- The CLI hides `sqa`'s `warn` output during tool runs unless `--debug`.
- `StockTechnicalAnalysis` and `StrategyLab` now read daily bars from SQA's
  market store (`sqa.db` in `SQA_DATA_DIR`) through the new `PriceHistory`
  mixin instead of fetching a Yahoo chart per call. `SQA::Stock` refreshes
  the store first, so a ticker the store has never seen is fetched and saved.
- `StockTechnicalAnalysis` output: `currency` removed, `as_of` (date of the
  latest bar used) added.
- Removed the now-unused `YahooFinance#price_chart`.
- `sqa` dependency floor: `>= 0.4.0`.
- Tests run against a throwaway data directory, never the real `sqa.db`.
- Added the `StrategyLab` tool: backtests a rule-based strategy (sma_cross,
  rsi_reversion, breakout) with `SQA::Lab` and returns a validated report
  with a PASS / CAUTION / FAIL verdict.
- Added `SQA::Advisor::IterationBudget`: at most 3 strategy evaluations per
  user request (`SQA_ADVISOR_LAB_BUDGET`), identical repeats refused.
- System prompt gained strategy-research rules (benchmark comparison first,
  numbers as computed, no re-running to flatter a result).
- Tool definitions now load under RubyLLM 1.x and 2.x (`tool_dsl.rb`).
- Terminal output reworked (`SQA::Advisor::CLI`, `SQA::Advisor::Terminal`):
  Markdown is rendered as it streams (styled headings, wrapped prose, boxed
  and aligned tables, bullets, quotes, code blocks); each tool call is one
  line, `⚙ Stock Price · HL … ✓ 0.4s` or `✗ <reason>`, with readable names
  instead of RubyLLM 2.x's `sqa--advisor--tools--…`. sqa's `debug_me` API-error
  log is hidden unless `--debug`. Options: `-m/--model`, `-d/--debug`,
  `--[no-]color`, `-v`, `-h`. Raw Markdown when piped or `NO_COLOR` is set.
  Ctrl+C now stops only the current answer, not the program.
- Tables wider than the terminal are no longer printed as raw Markdown: the
  widest columns are narrowed and cell text word-wraps inside its column
  (`SQA::Advisor::Terminal::Table`), with rules between multi-line rows.
  Only a table that cannot fit even at 3-character columns falls back to raw.
- Added `SQA::Advisor::FailureGuard` to stop tool retry loops (one request had
  called `StockPrice` 10 times against a rate-limited Yahoo). Enforced in code
  for every tool call: a failed call is never repeated with the same arguments
  in a request; a rate limit ("Too Many Requests"/429) closes that source for
  120 s, across requests (all Yahoo-backed tools share one source); after 6
  failures (`SQA_ADVISOR_FAILURE_LIMIT`) no further tools run in the request.
  Refused calls return a `Refused: ...` result and show as `✗ skipped: ...`.
  The system prompt now says the same thing in words.

## [0.1.0] - 2026-09-18
- Coordinated version bump to v0.1.0 across the SQA workspace.

## [0.3.0] - 2026-07-02
- Coordinated version bump to v0.3.0 across the SQA workspace.

## [0.1.0] - 2026-05-15

- Initial release
