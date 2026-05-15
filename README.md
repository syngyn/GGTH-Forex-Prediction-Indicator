# GGTH Forex Sentiment Indicator
**ForexSentimentIndicator.mq5 — MetaTrader 5 — v1.10**

A live dashboard indicator for MetaTrader 5 that combines news sentiment analysis with machine learning price predictions in a single overlay panel. It reads JSON files produced by the GGTH Python pipeline and renders them directly on the chart — no DLLs, no external dependencies, no separate window.

---

## What it does

The indicator watches two files written by the GGTH Python pipeline and refreshes the panel on a configurable timer (default every 30 seconds).

**News Sentiment** pulls from `forex_sentiment.json`, which is produced by running FinBERT, VADER, and TextBlob across recent news articles. The panel shows a composite score and direction for the current chart symbol, confidence in that score, and a full table of all monitored pairs and all eight major currencies so you can see the broader market picture at a glance.

**ML Predictions** pulls from `EURUSD_ea_signal.json` (symbol-specific), which is written by `unified_predictor_v9.py` after running its LSTM / Transformer / TCN / LightGBM ensemble. For each of three time horizons — 1H, 4H, and 1D — it shows the predicted directional move, the absolute predicted price target, a confidence bar, and ensemble standard deviation. The panel also shows the signal gate status (SIGNAL ACTIVE or VETO with reason) and the adaptive confidence floor.

**Accuracy tracking** measures how well each timeframe's predictions have actually performed over time. Every time the predictor writes a new signal, the indicator records the prediction and waits for the time window to expire before scoring the direction as a hit or miss. Results accumulate in a rolling window of up to 100 evaluations per timeframe and are displayed inline on each prediction row as `[65% 13/20]`. The confidence bar is automatically scaled down when accuracy is poor, and turns amber when the discount is material.

**Predicted price lines** are drawn directly on the price chart for every pending prediction — a horizontal line at the target price level from the prediction time to the evaluation deadline, a short connector showing the expected move from entry, and a text label showing the timeframe, percentage, and absolute price.

---

## Files

| File | Written by | Purpose |
|---|---|---|
| `forex_sentiment.json` | `main.py` | News sentiment for all pairs and currencies |
| `EURUSD_ea_signal.json` | `unified_predictor_v9.py` | ML predictions for this symbol |
| `EURUSD_pred_history.json` | The indicator itself | Accuracy stats and pending evaluations — survives restarts |

All three files live in the MT5 Common Files folder (`%APPDATA%\MetaQuotes\Terminal\Common\Files`) so the indicator and the Python pipeline always read and write to the same place.

---

## Panel sections

```
┌─────────────────────────────────────────────────────────────────┐
│ * FOREX SENTIMENT          EURUSD                    20:37 UTC  │
├─────────────────────────────────────────────────────────────────┤
│ NEWS SENTIMENT                                                   │
│   Score   ......+.....   +0.12   BULL ^                        │
│   Conf    ++++++..        0.78                                  │
│   7 pairs  8 currencies  78 article signals                     │
├─────────────────────────────────────────────────────────────────┤
│ ML PREDICTIONS   [Trending]    PRED   TARGET    CONF   STD  ACC │
│   1H  ^   +0.045%   1.08432   +++++...   s 0.0012  [65% 13/20] │
│   4H  ^   +0.031%   1.08418   ++++....   s 0.0021  [58%  7/12] │
│   1D  v   -0.006%   1.08371   ++......   s 0.0044  [-- / 3]    │
│   * SIGNAL ACTIVE   floor 0.050%   |   3 pending eval           │
├─────────────────────────────────────────────────────────────────┤
│ ALL PAIRS        SCORE BAR    SCORE   DIR    CONF               │
│ > EURUSD         ......+....  +0.12   BULL   0.78               │
│   GBPUSD         .....+.....  -0.11   NEUT   0.80               │
│   ...                                                            │
├─────────────────────────────────────────────────────────────────┤
│ CURRENCY STRENGTH                                                │
│   USD-  EURv  GBPv  JPY^    AUDv  CAD^  NZDv  CHF^            │
├─────────────────────────────────────────────────────────────────┤
│ * LIVE   Updated 20:37 (server)                            o30s │
└─────────────────────────────────────────────────────────────────┘
```

---

## Accuracy tracking and adaptive confidence

When the predictor writes a new signal, the indicator records the current bid price and the predicted change for each timeframe. After the time window expires (1 hour for 1H predictions, 4 hours for 4H, 24 hours for 1D), it fetches the actual price and checks whether the direction was correct.

The result updates a rolling counter capped at 100 evaluations. The confidence bar is then scaled by:

```
factor = clamp( accuracy × 2.0 − 0.5,  0.05,  1.0 )
```

At 50% accuracy the bar shrinks to half. At 75% it shows at full. Below 27.5% it collapses to near-empty. When accuracy has discounted the bar by more than 25%, it turns amber as a warning.

Accuracy colours on the ACC column: green ≥ 58%, amber 45–58%, red < 45%, grey while building up to the minimum 5 samples.

Everything is saved to `EURUSD_pred_history.json` after every evaluation so no data is lost when the indicator or MT5 is restarted.

---

## Installation

Run `setup.bat` and follow the wizard. It handles Python dependencies, MT5 connection testing, and indicator compilation in one pass.

To install manually: copy `ForexSentimentIndicator.mq5` to your `MQL5\Indicators\` folder, compile in MetaEditor (F7), and drag onto any forex chart.

**Key input:** leave `InpUseCommon = true`. This ensures the indicator reads from the same MT5 Common Files folder that the Python pipeline writes to.

---

## Requirements

- MetaTrader 5
- GGTH Python pipeline (`main.py` for sentiment, `unified_predictor_v9.py` for ML predictions)
- No DLLs, no third-party libraries in MQL5

---

## Inputs quick reference

| Input | Default | What it controls |
|---|---|---|
| `InpUseCommon` | true | Read from MT5 Common Files (must match Python config) |
| `InpRefreshSec` | 30 | Panel refresh interval in seconds |
| `InpShowML` | true | Show ML Predictions section and chart lines |
| `InpShowAccuracy` | true | Show ACC column (tracking always runs) |
| `InpShowPredLines` | true | Draw prediction lines on the price chart |
| `InpShowPairs` | true | Show All Pairs table |
| `InpShowCCY` | true | Show Currency Strength grid |
| `InpPanelWidth` | 1100 | Panel width in pixels (columns scale automatically) |
| `InpFontSize` | 12 | Base font size (row heights scale with this) |

All nine theme colours are also configurable. Defaults are tuned for a dark chart background.

---

## Version history

**v1.10** — Accuracy tracking, adaptive confidence bar, TARGET PRICE column, prediction lines on chart, pred_history.json persistence.

**v1.00** — Initial release. Sentiment panel, ML predictions, all-pairs table, currency strength grid.
