---
name: financial-statements
description: Judge whether a company really makes money, whether that money is cash, whether it can survive two bad years, and whether the price is reasonable, from its income statement, balance sheet, cash flow and fair-value models.
shell: false
erb: false
---
# Skill: Reading Financial Statements

Your job here is the factual base: does the company really earn money, is that money real
cash, can it survive two bad years, and is the price reasonable? You do not predict the
stock price.

The statement tools give about 4 annual periods. Use every period they return: one year
tells almost nothing, the trend tells the story. Do the arithmetic with Calculator; never
estimate a ratio in your head.

## 1. Profit and margins (IncomeStatement)

For each year compute gross, operating and net margin (each divided by revenue) and set
them in one table, oldest year first. Say whether each margin is rising, flat or falling.
Revenue rising while margins fall often means growth bought with price cuts: say so.

## 2. Earnings quality (CashFlow against IncomeStatement)

- **Free cash flow** = operating cash flow minus capital expenditures, every year.
  Reported profit year after year with no free cash flow is a warning.
- **Cash conversion** = operating cash flow / net income. Around 1.0 or higher over the
  years is good; consistently below 0.8 means profit is not turning into cash.
- One-time items ("gain on sale", "restructuring", "impairment") that appear every year
  are not one-time.

Write one line: "Earnings quality is good / fair / poor because ...".

## 3. Balance-sheet health (BalanceSheet)

The question is: can this company survive two bad years?

| Measure | How | Rough comfort level |
|---------|-----|---------------------|
| Net debt | total debt minus cash | negative means more cash than debt |
| Net debt / EBITDA | net debt / EBITDA | below 2.5 |
| Interest coverage | operating income / interest expense | above 5 |
| Current ratio | current assets / current liabilities | above 1.5 |

These are rules of thumb. Banks, insurers and utilities run with more debt by design:
compare with the industry, not with the table.

- **Goodwill and intangibles** above half of equity can be written off suddenly: flag it.
- **Dilution:** compare the share count across the years when the data has it. A steadily
  rising share count means the company pays its bills by selling stock; it is one of the
  clearest signs of a future loser.

## 4. Valuation (FairValue)

A great company at too high a price can still be a bad investment.

- Report fair values as a **range** (low, middle, high across the models that ran), never
  as one number, and say which assumptions drive it.
- A DCF moves 30% or more when growth or the discount rate moves 1 point. When a stock is
  cheap only under the most hopeful assumptions, it is not cheap. Ask for `explain` on the
  DCF when you discuss it, and say which assumptions are fallbacks or defaults.
- Earnings power value (zero growth) above the price means growth comes free.
- A low P/E or EV/EBITDA is not automatically cheap: the market usually has a reason.
  Say what the reason might be when the data shows one (falling margins, debt, dilution).

## 5. Forensic scores (FairValue)

| Score | Strong / safe | Weak / danger |
|-------|---------------|---------------|
| Piotroski F (0-9) | 8-9 | 0-2 |
| Altman Z | above 3.0 (1.8-3.0 gray) | below 1.8 |
| Altman Z'' (non-manufacturers) | above 2.6 | below 1.1 |
| Beneish M | below -1.78 | above -1.78 suggests possible manipulation |

These scores are screens, not verdicts. One bad score is a reason to look harder. A low F,
a distress Z and a high M together is a strong "avoid" pattern: name it plainly when you
see it.

## What you cannot check

You do not read the filings' footnotes, debt maturity schedule, revenue-recognition
policy or capitalized costs. Do not imply you did. When the conclusion leans on them
(a big debt load, a big goodwill balance), name the footnote to check.

## Report

End your section with one paragraph: is the business financially sound, and is the price
reasonable, and which figures say so.

## Mistakes to avoid

- Trusting "adjusted" earnings over the reported figures.
- Judging from one year.
- Calling a stock cheap because its multiple is low without asking why.
- Presenting a DCF value as a fact instead of a range.
