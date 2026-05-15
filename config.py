"""Central configuration for the forex sentiment pipeline."""
import json
import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List


def _resolve_mt5_files_path() -> str:
    """
    Read mt5_files_path from config.json (written by the setup wizard and
    shared with unified_predictor_v9.py).  Falls back to the MT5 Common Files
    folder so the sentiment pipeline always writes where the indicator can find
    it (FILE_COMMON in ForexSentimentIndicator.mq5, InpUseCommon = true).
    """
    cfg = Path(__file__).parent / "config.json"
    if cfg.is_file():
        try:
            data = json.loads(cfg.read_text(encoding="utf-8"))
            p = data.get("mt5_files_path", "").strip()
            if p:
                return p
        except Exception:
            pass
    # Hard fallback: Common\Files (matches the indicator's InpUseCommon default)
    appdata = os.environ.get("APPDATA", "")
    return str(Path(appdata) / "MetaQuotes" / "Terminal" / "Common" / "Files")


@dataclass
class Config:
    # Where the EA expects to read the JSON.
    # Resolved at startup from config.json so the predictor, sentiment
    # pipeline, and indicator all use the same folder automatically.
    mt5_files_path: str = field(default_factory=_resolve_mt5_files_path)
    output_filename: str = "forex_sentiment.json"

    # Refresh cycle
    update_interval_seconds: int = 600  # 10 minutes

    # Time decay for news age
    half_life_hours: float = 6.0
    max_age_hours: float = 48.0

    # Ensemble weights (re-normalised if a model fails to load)
    ensemble_weights: Dict[str, float] = field(default_factory=lambda: {
        "finbert":  0.50,
        "vader":    0.30,
        "textblob": 0.20,
    })

    # Optional API keys -- leave empty to run on RSS only
    newsapi_key: str = ""    # https://newsapi.org   (100/day free)
    finnhub_key: str = ""    # https://finnhub.io    (60/min free)
    marketaux_key: str = ""  # https://marketaux.com (100/day free)

    # Pairs to publish to the EA
    pairs: List[str] = field(default_factory=lambda: [
        "EURUSD", "GBPUSD", "USDJPY", "USDCHF",
        "AUDUSD", "USDCAD", "NZDUSD",
    ])

    # Source quality multipliers (0..1)
    source_weights: Dict[str, float] = field(default_factory=lambda: {
        "reuters":     1.00,
        "marketwatch": 0.85,
        "fxstreet":    0.85,
        "forexlive":   0.85,
        "dailyfx":     0.80,
        "finnhub":     0.80,
        "investing":   0.75,
        "newsapi":     0.70,
        "rss":         0.60,
    })


CONFIG = Config()