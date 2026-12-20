---
name: technical-analysis
description: Read price, volume and positioning to judge the trend, momentum, conviction, key levels, volatility and relative strength, and combine them into a confirms-or-contradicts summary rather than a prediction.
shell: false
erb: false
---
# Skill: Technical Analysis and Market Behavior

Technical analysis helps decide *when* to act and *when a view is wrong*. It reads what
market participants are actually doing with their money.

- It **can** help with timing, exit levels, spotting strength or weakness, and risk.
- It **cannot** say what a company is worth, and many popular chart patterns show little
  predictive power when tested carefully.

Treat it as confirmation and risk control, never as a crystal ball. Ask for at least 1y of
history; 2y when the long-term trend matters.

## 1. Trend first

The trend is the most useful thing a chart says.

- Price above a **rising 200-day** average: long-term uptrend. Below a **falling** one:
  long-term downtrend. The 50-day is the intermediate trend.
- 50-day crossing the 200-day (golden or death cross) is slow and lagging: it confirms a
  trend, it does not predict one.
- "Cheap and getting cheaper" is how many losers behave. A clear long-term downtrend is a
  caution even when fundamentals look cheap.

## 2. Momentum

| Indicator | How to read it |
|-----------|----------------|
| RSI(14) | above 70 overbought, below 30 oversold; in strong trends it stays extreme for weeks |
| MACD | crossing above its signal line suggests rising momentum |
| Rate of change | 12-month return (excluding the last month) is the classic momentum measure (Indicator `roc`) |

"Oversold" does not mean "about to rise": in a downtrend stocks stay oversold. Price at a
new high while RSI or MACD is not is a **divergence**: fading momentum, a warning, not a
sell signal.

## 3. Volume

- Breakouts on 1.5-2x average volume are more likely to hold; on light volume, to fail.
- Heavy volume on down days in an uptrend suggests distribution; heavy volume on up days
  after a long decline suggests accumulation.
- OBV (and Indicator `ad`) summarize whether volume flows in or out.

## 4. Levels and volatility

- Support and resistance: prior swing highs and lows, round numbers, and the 50- and
  200-day averages. Name the levels with their prices.
- **ATR(14)** is the typical daily range. A stop closer than 1x ATR is hit by ordinary
  noise; RiskMetrics gives a 2x ATR stop level.
- Narrowing Bollinger Bands ("squeeze") often come before a big move, without saying
  which direction.

## 5. Relative strength

A stock up 5% while its sector is up 15% is weak. Compare its return with SPY and, when you
know it, the sector ETF (RiskMetrics with that benchmark, over the same range). Leaders
often show relative strength early, falling less in pullbacks; future losers often lag for
months before bad news is public.

## 6. Combine the signals

No single indicator is reliable, and most are variations on price and moving averages.
Look for agreement among independent views:

| Signal | Bullish | Bearish |
|--------|---------|---------|
| Trend | above a rising 200-day | below a falling 200-day |
| Momentum | strong 12-month return, RSI holding above 40 | negative momentum, RSI failing below 60 |
| Volume | rising on up days | rising on down days |
| Relative strength | beating SPY and sector | lagging both |

Count how many agree, and say so.

## Report

A small table of the signals above with their values and dates, the key levels, the ATR
stop, and one line: "The technical picture is constructive / mixed / weak because ...".
The writer decides how it fits the fundamental view.

## Mistakes to avoid

- Calling a stock a buy because it is oversold in a long downtrend.
- Naming chart patterns (head-and-shoulders, triangles) the numbers do not show.
- Stops so tight that daily noise triggers them.
- Presenting signals as proof instead of probability.
