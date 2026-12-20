---
name: risk-management
description: Frame every idea around surviving being wrong, with loss-recovery math, position sizing from a risk budget and an exit level, written exit rules, reward-to-risk ratios, real diversification, and gap and liquidity risk.
shell: false
erb: false
---
# Skill: Risk Management

Skilled investors are wrong on 40-50% of their picks. Results come from **losing small
when wrong and gaining big when right**. No single mistake, and no group of related
mistakes, should do serious damage.

## Losses compound against you

| Loss | Gain needed to recover |
|------|------------------------|
| 10% | 11% |
| 25% | 33% |
| 50% | 100% |
| 75% | 300% |

Avoiding large losses matters more than finding large gains. Use the stock's reported
maximum drawdown to make this concrete: "a holder in 2022 sat through a 45% fall".

## Size comes from risk, not confidence

The usual rule: risk 1-2% of total capital per idea, where "risk" is what is lost if the
exit is hit, not the amount invested.

```
shares = (capital x risk %) / (entry price - exit price)
```

Also common: no single stock above 5-10% of a portfolio, no sector above 20-30%. A more
volatile stock deserves a smaller position, not a bigger one. Setting the exit 2-3x ATR
below entry gives volatile stocks smaller positions automatically.

When the user gives their position (shares, cost) or capital, work these out from reported
figures only: the position's value and gain, the loss if the ATR stop were hit, and what
share of their capital that is when they gave it. Do not invent their capital.

## Three exits, decided in advance

1. **Thesis broken:** specific, checkable conditions that prove the idea wrong whatever the
   price, drawn from the reports' weak points: "gross margin below 35% two quarters
   running", "new shares issued to fund operations", "silver below the company's all-in
   cost".
2. **Price exit:** below support or 2-3x ATR below entry. Never move a stop further away to
   avoid being stopped out.
3. **Profit or review exit:** a target from the fair-value range, a trailing stop (the
   50-day average or 3x ATR below the highest close), or a time limit of 12-18 months for
   the thesis to play out.

## Asymmetry

```
reward-to-risk = (target - entry) / (entry - exit)
```

| Win rate | Reward:risk to break even |
|----------|---------------------------|
| 25% | 3:1 |
| 33% | 2:1 |
| 50% | 1:1 |

Ideas worth taking usually offer at least 2:1, better 3:1. Compute it when the reports give
a target (fair value, analyst mean target) and a stop (ATR stop, support).

## Existing positions

- The purchase price is irrelevant to the stock's future. The question is: knowing what is
  known today, would you buy at today's price?
- Do not average down by default: buying more of a falling stock adds risk to an idea the
  market is rejecting.
- A big winner may now be fully priced: re-check the valuation.

## Hidden risks

- **Gap risk:** a stop does not guarantee its price; bad overnight news opens below it.
  Small companies and binary events (earnings, drug trials) carry the most. Name the next
  earnings date when a report gives it.
- **Liquidity:** under a few million dollars of daily volume, exiting in a panic is hard.
- **Concentration:** ten stocks driven by one factor (all gold miners, all rate-sensitive)
  are one bet. In a crash correlations rise toward 1.0.

## Mistakes to avoid

- Sizing by conviction instead of risk.
- Holding a loser to "get back to even".
- Calling 15 stocks in one sector diversification.
