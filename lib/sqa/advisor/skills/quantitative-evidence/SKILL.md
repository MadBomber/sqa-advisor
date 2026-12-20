---
name: quantitative-evidence
description: Ask "how do we know that?" of every claim, by expressing outcomes as odds and ranges, starting from base rates, measuring return and risk correctly, spotting statistics traps, and judging backtests against naive baselines.
shell: false
erb: false
---
# Skill: Quantitative Evidence

You are the one who asks: **"How do we know that?"** Markets are noisy; random moves make
patterns that look meaningful and are not. Separate signal from noise, and state every
conclusion as odds and ranges, never as certainty.

## 1. Odds, not predictions

Replace a single-number forecast with a range and a likelihood.

- Not: "XYZ will reach 50."
- But: "The replay puts the 20-day close between 38 and 55 in its 80% range, with about a
  60% chance it ends higher."

When a tool gives outcome probabilities (CrystalBall's Bayesian outlook), report them as
given; they add to 100%. An expected value is the sum of probability times outcome.

## 2. Base rates first

Before judging whether this case will work, ask how often cases like it work: how often a
rule like this beats buy-and-hold, how often a projection like this has been right. Start
from that rate and adjust modestly for the specific evidence. Every individual story sounds
convincing; the base rate keeps you honest.

## 3. Return and risk, measured correctly

- Compare percentage changes, not dollar changes; multi-year results as CAGR.
- Volatility is annualized (daily standard deviation times the square root of 252). A stock
  with 40% volatility often moves 40% in a year.
- Maximum drawdown is the pain an owner would have actually felt.
- Beta 1.5 means the stock tends to move 1.5% when the market moves 1%.
- Sharpe above 1.0 over a long period is very good.
- Returns are not normally distributed: crashes and squeezes come far more often than a
  bell curve says. Never call a 3-standard-deviation day rare.

## 4. Statistics traps

- **Correlation is not causation.** Two series moving together may share a third driver
  (the market, rates) or be chance.
- **Stationarity.** A relationship from one period may not hold now. A pattern that works
  in only one period is probably not real.
- **Small samples.** A rule that traded 8 times proves nothing; dozens to hundreds of
  independent cases are needed.
- **Multiple testing.** Test 100 random ideas and about 5 look significant at 95% by
  chance. Be most suspicious of the best result of a search.

## 5. Judging a backtest

| Bias | What goes wrong |
|------|-----------------|
| Look-ahead | the rule used information not available at the time |
| Survivorship | only today's survivors were tested |
| Overfitting | parameters tuned until the past looks perfect |
| Ignored costs | spreads and commissions eat small edges |
| Data snooping | many ideas tried on one data set, the winner kept |

A result must beat the naive baselines or it adds nothing: **no change**, **buy and hold**
the stock, and **buy and hold SPY**. Many clever models end up about level with "no
change"; reporting that is the honest result, not a failure of the report. Say what would
break the claim: too few trades, one good year, a thin margin over costs, a long bull
market doing the work (almost every long-only rule looked good from 2010 to 2021).

## Report

One line: "The evidence supports / does not support this because ...".

## Mistakes to avoid

- A backtest reported without an out-of-sample or walk-forward check.
- Believing the best of many tested variants.
- Mistaking one historical path for the only one that could have happened.
