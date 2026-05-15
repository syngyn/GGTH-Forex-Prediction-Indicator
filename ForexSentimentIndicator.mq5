//+------------------------------------------------------------------+
//|  ForexSentimentIndicator.mq5                                     |
//|  GGTH — News Sentiment + ML Predictions Dashboard               |
//|  Author : Jason Rusk  (GGTH 2026)   Version : 1.10             |
//|                                                                  |
//|  Reads two JSON files written by the Python pipeline:           |
//|    * forex_sentiment.json      (news sentiment, all pairs)      |
//|    * {SYMBOL}_ea_signal.json   (ML predictions for this chart)  |
//|  and renders a live dashboard panel directly on the chart.      |
//|                                                                  |
//|  v1.10 -- Prediction accuracy tracking + adaptive confidence    |
//|    * Records each prediction set when signal timestamp changes   |
//|    * Evaluates direction accuracy when the time window expires   |
//|    * Per-TF accuracy shown as [ACC% HITS/TOTAL] on each row    |
//|    * Confidence bar adapted by rolling accuracy (min 5 samples) |
//|    * Adapted bar turns amber when accuracy materially discounts  |
//|    * History persisted to {SYMBOL}_pred_history.json            |
//|                                                                  |
//|  INSTALLATION:                                                   |
//|    Run install_indicator.bat -- it copies and compiles this     |
//|    file automatically.  Or:                                     |
//|    1. Copy to  ...\MQL5\Indicators\                              |
//|    2. Open MetaEditor (F4), compile with F7                     |
//|    3. Drag "ForexSentimentIndicator" onto any chart             |
//+------------------------------------------------------------------+
#property copyright   "GGTH 2026 -- Jason Rusk"
#property version     "1.10"
#property description "GGTH: Live news sentiment + ML prediction dashboard with accuracy tracking."
#property strict

#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

//==================================================================
//  INPUTS
//==================================================================

sinput string _Sep0 = "---- File Settings -------------------------------------";
input  bool   InpUseCommon    = true;   // Use MT5 Common Files folder (recommended)
input  string InpCustomFolder = "";     // Custom folder path  (leave blank = auto)

sinput string _Sep1 = "---- Display Settings ----------------------------------";
input  int    InpRefreshSec   = 30;    // Data refresh interval (seconds)
input  int    InpPanelX       = 12;    // Panel left edge (pixels from chart edge)
input  int    InpPanelY       = 50;    // Panel top edge  (pixels from chart top)
input  int    InpFontSize     = 12;    // Font size
input  bool   InpShowML       = true;  // Show ML Predictions section
input  bool   InpShowAccuracy  = true;  // Show per-TF accuracy column (tracking always on)
input  bool   InpShowPredLines = true;  // Draw predicted price levels on chart
input  bool   InpShowPairs     = true;  // Show All-Pairs sentiment table
input  bool   InpShowCCY      = true;  // Show Currency Strength section

sinput string _Sep1b = "---- Spacing Settings ----------------------------------";
input  int    InpRowSpacing   = 40;    // Extra row spacing
input  int    InpInnerMargin  = 50;    // Inner vertical margin per section
input  int    InpPanelWidth   = 1100;  // Panel width in pixels

sinput string _Sep2 = "---- Theme Colours -------------------------------------";
input  color  InpBgColor     = C'10,14,20';    // Panel background
input  color  InpCardColor   = C'20,28,40';    // Section card background
input  color  InpHdrColor    = C'12,60,130';   // Header bar background
input  color  InpTextColor   = C'226,232,240'; // Main text
input  color  InpDimColor    = C'90,106,122';  // Dim / label text
input  color  InpAccentColor = C'0,201,167';   // Accent  (LIVE dot, headings)
input  color  InpBullColor   = C'34,197,94';   // Bullish green
input  color  InpBearColor   = C'239,68,68';   // Bearish red
input  color  InpNeutColor   = C'148,163,184'; // Neutral grey

//==================================================================
//  CONSTANTS
//==================================================================
#define PFX              "FSI_"  // Object name prefix (unique per instance)
#define MAX_PAIRS        10      // Maximum pairs to show
#define MAX_CCYS         8       // Maximum currencies
#define BAR_W            12      // Score-bar character width
#define MAX_PENDING      60      // Max pending prediction records
#define MAX_HIST_PER_TF  100     // Rolling accuracy window size per TF
#define MIN_ACC_SAMPLES  5       // Minimum evaluated samples before % is shown

#define CH_FULL   "+"
#define CH_EMPTY  "."
#define CH_UP     "^"
#define CH_DN     "v"
#define CH_DASH   "-"
#define CH_BULLET "*"
#define CH_WARN   "!"
#define CH_CROSS  "X"
#define CH_RIGHT  ">"

//==================================================================
//  DATA STRUCTURES
//==================================================================
struct TSentPair
{
    string pair;
    double score;
    double confidence;
    string base_ccy;
    string quote_ccy;
    double base_score;
    double quote_score;
};

struct TSentCurrency
{
    string ccy;
    double score;
    double confidence;
    int    n;
};

struct TMlSignal
{
    bool   valid;
    bool   trade_allowed;
    string regime;
    string veto_reason;
    double confidence_floor;
    double chg_1H, std_1H;
    double chg_4H, std_4H;
    double chg_1D, std_1D;
    long   last_updated_utc;
};

// One pending prediction waiting for its time window to expire
struct TPredRecord
{
    string tf;            // "1H", "4H", or "1D"
    long   pred_time;     // last_updated_utc from ea_signal
    double entry_price;   // Bid at recording time (denominator for actual chg)
    double pred_chg_pct;  // Predicted pct change (sign = direction)
    long   eval_time;     // pred_time + TF_seconds (when to score)
};

// Rolling hit/miss counters for one timeframe
struct TTFAccuracy
{
    int hits;
    int total;
};

//==================================================================
//  GLOBALS
//==================================================================
TSentPair     g_pairs[];
TSentCurrency g_ccys[];
TMlSignal     g_ml;

int      g_pair_count = 0;
int      g_ccy_count  = 0;
string   g_sent_ts    = "";
bool     g_data_ok    = false;
datetime g_last_read  = 0;
int      g_rh         = 0;
int      g_panel_h    = 0;

// Section Y-start positions
int g_yHdr   = 0;
int g_ySent  = 0;
int g_yML    = 0;
int g_yPairs = 0;
int g_yCCY   = 0;
int g_yFtr   = 0;

// Section heights
int g_shHdr   = 0;
int g_shSent  = 0;
int g_shML    = 0;
int g_shPairs = 0;
int g_shCCY   = 0;
int g_shFtr   = 0;

// Accuracy tracking
TPredRecord g_pending[];
int         g_pending_count  = 0;
TTFAccuracy g_acc[3];              // [0]=1H  [1]=4H  [2]=1D
long        g_last_signal_ts = 0;  // last_updated_utc already recorded

//==================================================================
//  FILE I/O
//==================================================================
string ReadFile(const string filename)
{
    string path  = filename;
    int    flags = FILE_READ | FILE_BIN;

    if(InpCustomFolder != "")
        path = InpCustomFolder + "\\" + filename;
    else if(InpUseCommon)
        flags |= FILE_COMMON;

    int h = FileOpen(path, flags);
    if(h == INVALID_HANDLE) return "";

    ulong sz = FileSize(h);
    string result = "";
    if(sz > 0 && sz < 2000000)
    {
        uchar buf[];
        ArrayResize(buf, (int)sz + 1);
        uint rd = FileReadArray(h, buf, 0, (int)sz);
        if(rd > 0)
        {
            buf[rd] = 0;
            result = CharArrayToString(buf, 0, rd, CP_UTF8);
        }
    }
    FileClose(h);
    return result;
}

bool WriteFile(const string filename, const string content)
{
    string path  = filename;
    int    flags = FILE_WRITE | FILE_BIN;

    if(InpCustomFolder != "")
        path = InpCustomFolder + "\\" + filename;
    else if(InpUseCommon)
        flags |= FILE_COMMON;

    int h = FileOpen(path, flags);
    if(h == INVALID_HANDLE) return false;

    uchar buf[];
    // StringToCharArray includes null terminator; exclude it when writing
    int len = StringToCharArray(content, buf, 0, WHOLE_ARRAY, CP_UTF8);
    if(len > 1)
        FileWriteArray(h, buf, 0, len - 1);
    FileClose(h);
    return true;
}

//==================================================================
//  JSON PARSING UTILITIES
//  Simple string-search approach -- no external DLLs required.
//==================================================================

double JDouble(const string &j, const string key, const double def = 0.0)
{
    string srch = "\"" + key + "\"";
    int p = StringFind(j, srch);
    if(p < 0) return def;
    p = StringFind(j, ":", p + StringLen(srch));
    if(p < 0) return def;
    p++;
    while(p < StringLen(j) &&
          (StringGetCharacter(j,p)==' ' || StringGetCharacter(j,p)=='\t')) p++;

    string v = "";
    for(int i = p; i < MathMin(p+28, StringLen(j)); i++)
    {
        ushort c = StringGetCharacter(j, i);
        if(c==',' || c=='}' || c==']' || c=='\n' || c=='\r' || c==' ') break;
        v += ShortToString(c);
    }
    return (v == "") ? def : StringToDouble(v);
}

long JLong(const string &j, const string key, const long def = 0)
{
    return (long)JDouble(j, key, (double)def);
}

string JString(const string &j, const string key, const string def = "")
{
    string srch = "\"" + key + "\"";
    int p = StringFind(j, srch);
    if(p < 0) return def;
    p = StringFind(j, ":", p + StringLen(srch));
    if(p < 0) return def;
    p++;
    while(p < StringLen(j) && StringGetCharacter(j,p)==' ') p++;
    if(StringGetCharacter(j,p) != '"') return def;
    p++;
    string v = "";
    for(int i = p; i < StringLen(j); i++)
    {
        ushort c = StringGetCharacter(j, i);
        if(c == '"') break;
        v += ShortToString(c);
    }
    return v;
}

bool JBool(const string &j, const string key, const bool def = false)
{
    string srch = "\"" + key + "\"";
    int p = StringFind(j, srch);
    if(p < 0) return def;
    p = StringFind(j, ":", p + StringLen(srch));
    if(p < 0) return def;
    p++;
    while(p < StringLen(j) && StringGetCharacter(j,p)==' ') p++;
    return (StringSubstr(j, p, 4) == "true");
}

string JArrayItem(const string &j, const string arr_key, const int idx)
{
    int p = StringFind(j, "\"" + arr_key + "\"");
    if(p < 0) return "";
    p = StringFind(j, "[", p + StringLen(arr_key) + 2);
    if(p < 0) return "";
    p++;

    int cur = -1;
    for(int i = p; i < StringLen(j); i++)
    {
        ushort c = StringGetCharacter(j, i);
        if(c == ']') break;
        if(c == '{')
        {
            cur++;
            if(cur == idx)
            {
                int depth = 1, start = i;
                for(int k = i+1; k < StringLen(j); k++)
                {
                    ushort d = StringGetCharacter(j, k);
                    if(d == '{') depth++;
                    else if(d == '}') { depth--; if(depth==0) return StringSubstr(j,start,k-start+1); }
                }
            }
        }
    }
    return "";
}

int JArrayCount(const string &j, const string arr_key)
{
    int p = StringFind(j, "\"" + arr_key + "\"");
    if(p < 0) return 0;
    p = StringFind(j, "[", p);
    if(p < 0) return 0;
    p++;
    int count = 0, depth = 0;
    for(int i = p; i < StringLen(j); i++)
    {
        ushort c = StringGetCharacter(j, i);
        if(c == '{') { if(depth==0) count++; depth++; }
        else if(c == '}') depth--;
        else if(c == ']' && depth==0) break;
    }
    return count;
}

string JCurrencyObj(const string &j, const string ccy)
{
    int p = StringFind(j, "\"currencies\"");
    if(p < 0) return "";
    p = StringFind(j, "{", p + 12);
    if(p < 0) return "";

    string srch = "\"" + ccy + "\"";
    int q = StringFind(j, srch, p);
    if(q < 0) return "";
    q = StringFind(j, "{", q + StringLen(srch));
    if(q < 0) return "";

    int depth = 1, start = q;
    for(int i = q+1; i < StringLen(j); i++)
    {
        ushort c = StringGetCharacter(j, i);
        if(c == '{') depth++;
        else if(c == '}') { depth--; if(depth==0) return StringSubstr(j,start,i-start+1); }
    }
    return "";
}

//==================================================================
//  DATA PARSING
//==================================================================
bool ParseSentiment(const string &j)
{
    if(StringLen(j) < 15) return false;

    g_sent_ts = JString(j, "timestamp");
    int np    = MathMin(JArrayCount(j, "pairs"), MAX_PAIRS);
    ArrayResize(g_pairs, np);
    g_pair_count = 0;

    for(int i = 0; i < np; i++)
    {
        string obj = JArrayItem(j, "pairs", i);
        if(obj == "") continue;
        g_pairs[g_pair_count].pair        = JString(obj, "pair");
        g_pairs[g_pair_count].score       = JDouble(obj, "score");
        g_pairs[g_pair_count].confidence  = JDouble(obj, "confidence");
        g_pairs[g_pair_count].base_ccy    = JString(obj, "base");
        g_pairs[g_pair_count].quote_ccy   = JString(obj, "quote");
        g_pairs[g_pair_count].base_score  = JDouble(obj, "base_score");
        g_pairs[g_pair_count].quote_score = JDouble(obj, "quote_score");
        g_pair_count++;
    }

    string known_ccys[] = {"USD","EUR","GBP","JPY","AUD","CAD","NZD","CHF"};
    ArrayResize(g_ccys, MAX_CCYS);
    g_ccy_count = 0;

    for(int i = 0; i < ArraySize(known_ccys); i++)
    {
        string cobj = JCurrencyObj(j, known_ccys[i]);
        if(cobj == "") continue;
        g_ccys[g_ccy_count].ccy        = known_ccys[i];
        g_ccys[g_ccy_count].score      = JDouble(cobj, "score");
        g_ccys[g_ccy_count].confidence = JDouble(cobj, "confidence");
        g_ccys[g_ccy_count].n          = (int)JLong(cobj, "n");
        g_ccy_count++;
    }

    return (g_pair_count > 0);
}

bool ParseMlSignal(const string &j)
{
    ZeroMemory(g_ml);
    if(StringLen(j) < 15) return false;

    g_ml.valid            = true;
    g_ml.trade_allowed    = JBool  (j, "trade_allowed");
    g_ml.regime           = JString(j, "regime",      "unknown");
    g_ml.veto_reason      = JString(j, "veto_reason", "");
    g_ml.confidence_floor = JDouble(j, "confidence_floor");
    g_ml.last_updated_utc = JLong  (j, "last_updated_utc");

    g_ml.chg_1H = JDouble(j, "change_1H_pct");
    g_ml.std_1H = JDouble(j, "ensemble_std_1H");
    g_ml.chg_4H = JDouble(j, "change_4H_pct");
    g_ml.std_4H = JDouble(j, "ensemble_std_4H");
    g_ml.chg_1D = JDouble(j, "change_1D_pct");
    g_ml.std_1D = JDouble(j, "ensemble_std_1D");

    return true;
}

// Strip broker suffix:  EURUSDm  ->  EURUSD
string CleanSymbol()
{
    string s = Symbol();
    while(StringLen(s) > 6)
    {
        ushort c = StringGetCharacter(s, StringLen(s)-1);
        if(c >= 'A' && c <= 'Z') break;
        s = StringSubstr(s, 0, StringLen(s)-1);
    }
    if(StringLen(s) > 7) s = StringSubstr(s, 0, 6);
    return s;
}

int FindCurrentPair()
{
    string sym = CleanSymbol();
    for(int i = 0; i < g_pair_count; i++)
        if(g_pairs[i].pair == sym) return i;
    return -1;
}

//==================================================================
//  PREDICTION ACCURACY HELPERS
//==================================================================

// TF array index: 0=1H  1=4H  2=1D
int TFIdx(const string tf)
{
    if(tf == "1H") return 0;
    if(tf == "4H") return 1;
    if(tf == "1D") return 2;
    return -1;
}

// Seconds in each TF
long TFSeconds(const string tf)
{
    if(tf == "1H") return  3600;
    if(tf == "4H") return 14400;
    if(tf == "1D") return 86400;
    return 3600;
}

// History file lives in the same folder as the signal files
string HistoryFilename()
{
    return CleanSymbol() + "_pred_history.json";
}

// Accuracy rate in [0,1], or -1.0 when fewer than MIN_ACC_SAMPLES evaluated
double AccuracyRate(int tf_idx)
{
    if(tf_idx < 0 || tf_idx > 2)             return -1.0;
    if(g_acc[tf_idx].total < MIN_ACC_SAMPLES) return -1.0;
    return (double)g_acc[tf_idx].hits / (double)g_acc[tf_idx].total;
}

// Raw confidence proxy scaled down by rolling accuracy.
// 50% accuracy => 0.50x, 75% => 1.00x, 100% => 1.00x (capped).
// Returns raw_conf unchanged when fewer than MIN_ACC_SAMPLES exist.
double AdaptedConf(double raw_conf, int tf_idx)
{
    double rate = AccuracyRate(tf_idx);
    if(rate < 0.0) return raw_conf;
    // Linear: factor = rate*2 - 0.5, clamped to [0.05, 1.0]
    double factor = MathMax(0.05, MathMin(1.0, rate * 2.0 - 0.5));
    return raw_conf * factor;
}

// Text for the accuracy column
// Shows "[65% 13/20]" or "[-- / 3]" while building up to MIN_ACC_SAMPLES
string AccuracyLabel(int tf_idx)
{
    int    h    = g_acc[tf_idx].hits;
    int    t    = g_acc[tf_idx].total;
    double rate = AccuracyRate(tf_idx);
    if(rate < 0.0)
        return " [-- / " + IntegerToString(t) + "]";
    int pct = (int)MathRound(rate * 100.0);
    return " [" + IntegerToString(pct) + "% " +
           IntegerToString(h) + "/" + IntegerToString(t) + "]";
}

// Colour for accuracy text
// Green >= 58%,  Amber 45-58%,  Red < 45%,  Dim = not enough data yet
color AccuracyColor(int tf_idx)
{
    double rate = AccuracyRate(tf_idx);
    if(rate < 0.0)   return InpDimColor;
    if(rate >= 0.58) return InpBullColor;
    if(rate >= 0.45) return C'245,158,11';  // amber
    return InpBearColor;
}

//==================================================================
//  PREDICTION HISTORY PERSISTENCE
//  Written to {SYMBOL}_pred_history.json alongside the signal files.
//  Re-loaded on OnInit so accuracy survives indicator restarts.
//==================================================================

string BuildHistoryJson()
{
    string tfs[] = {"1H","4H","1D"};
    string j = "{\n";
    j += "  \"version\":1,\n";
    j += "  \"last_signal_ts\":" + IntegerToString(g_last_signal_ts) + ",\n";
    j += "  \"stats\":{\n";
    for(int i = 0; i < 3; i++)
    {
        j += "    \"" + tfs[i] + "\":{\"hits\":" + IntegerToString(g_acc[i].hits) +
             ",\"total\":" + IntegerToString(g_acc[i].total) + "}";
        j += (i < 2) ? ",\n" : "\n";
    }
    j += "  },\n";
    j += "  \"pending\":[\n";
    for(int i = 0; i < g_pending_count; i++)
    {
        j += "    {\"tf\":\"" + g_pending[i].tf + "\",";
        j += "\"pt\":"  + IntegerToString(g_pending[i].pred_time)    + ",";
        j += "\"ep\":"  + DoubleToString(g_pending[i].entry_price, 5) + ",";
        j += "\"pc\":"  + DoubleToString(g_pending[i].pred_chg_pct,6) + ",";
        j += "\"et\":"  + IntegerToString(g_pending[i].eval_time)    + "}";
        j += (i < g_pending_count - 1) ? ",\n" : "\n";
    }
    j += "  ]\n";
    j += "}";
    return j;
}

void SavePredHistory()
{
    WriteFile(HistoryFilename(), BuildHistoryJson());
}

void LoadPredHistory()
{
    ZeroMemory(g_acc);
    g_pending_count  = 0;
    g_last_signal_ts = 0;
    ArrayResize(g_pending, MAX_PENDING);

    string j = ReadFile(HistoryFilename());
    if(StringLen(j) < 10) return;

    g_last_signal_ts = JLong(j, "last_signal_ts");

    // -- Stats block -----------------------------------------------
    // Parse within the "stats":{...} section to avoid false matches
    // against field names inside the pending records array.
    string tfs[] = {"1H","4H","1D"};
    int sp = StringFind(j, "\"stats\"");
    if(sp >= 0)
    {
        int ob = StringFind(j, "{", sp + 7);
        if(ob >= 0)
        {
            int depth = 1, cb = -1;
            for(int k = ob + 1; k < StringLen(j); k++)
            {
                ushort c = StringGetCharacter(j, k);
                if(c == '{') depth++;
                else if(c == '}') { depth--; if(depth == 0) { cb = k; break; } }
            }
            if(cb > ob)
            {
                string sb = StringSubstr(j, ob, cb - ob + 1);
                for(int i = 0; i < 3; i++)
                {
                    int tp = StringFind(sb, "\"" + tfs[i] + "\"");
                    if(tp < 0) continue;
                    int tob = StringFind(sb, "{", tp);
                    int tcb = StringFind(sb, "}", tob);
                    if(tob < 0 || tcb <= tob) continue;
                    string obj     = StringSubstr(sb, tob, tcb - tob + 1);
                    g_acc[i].hits  = (int)JLong(obj, "hits");
                    g_acc[i].total = (int)JLong(obj, "total");
                }
            }
        }
    }

    // -- Pending records -------------------------------------------
    // Skip records whose eval window has already passed.
    int np = MathMin(JArrayCount(j, "pending"), MAX_PENDING);
    for(int i = 0; i < np; i++)
    {
        string obj = JArrayItem(j, "pending", i);
        if(obj == "") continue;
        long et = JLong(obj, "et");
        if(et <= (long)TimeCurrent()) continue;   // expired
        if(g_pending_count >= MAX_PENDING) break;

        g_pending[g_pending_count].tf           = JString(obj, "tf");
        g_pending[g_pending_count].pred_time    = JLong  (obj, "pt");
        g_pending[g_pending_count].entry_price  = JDouble(obj, "ep");
        g_pending[g_pending_count].pred_chg_pct = JDouble(obj, "pc");
        g_pending[g_pending_count].eval_time    = et;
        g_pending_count++;
    }
}

//==================================================================
//  ACCURACY EVALUATION  (called every timer tick inside LoadData)
//==================================================================

void EvaluatePending()
{
    if(g_pending_count == 0) return;

    long now     = (long)TimeCurrent();
    bool changed = false;
    int  new_cnt = 0;

    for(int i = 0; i < g_pending_count; i++)
    {
        if(now < g_pending[i].eval_time)
        {
            // Not yet due -- keep
            if(new_cnt != i) g_pending[new_cnt] = g_pending[i];
            new_cnt++;
            continue;
        }

        // -- Evaluation window has passed --------------------------
        double eval_price = 0.0;
        double prices[];
        if(CopyClose(Symbol(), PERIOD_CURRENT,
                     (datetime)g_pending[i].eval_time, 1, prices) > 0
           && prices[0] > 0.0)
        {
            eval_price = prices[0];
        }
        else
        {
            eval_price = SymbolInfoDouble(Symbol(), SYMBOL_BID);
        }

        if(eval_price <= 0.0 || g_pending[i].entry_price <= 0.0)
        {
            changed = true;
            continue;   // can't score cleanly -- discard
        }

        double actual_chg = (eval_price - g_pending[i].entry_price)
                            / g_pending[i].entry_price * 100.0;

        // Direction hit: prediction sign matches actual sign, prediction non-trivial
        bool hit = (MathAbs(g_pending[i].pred_chg_pct) > 0.001 &&
                    actual_chg * g_pending[i].pred_chg_pct > 0.0);

        int idx = TFIdx(g_pending[i].tf);
        if(idx >= 0)
        {
            // Rolling window: proportionally decay when full
            if(g_acc[idx].total >= MAX_HIST_PER_TF)
            {
                double rate      = (g_acc[idx].total > 0)
                                   ? (double)g_acc[idx].hits / g_acc[idx].total
                                   : 0.5;
                g_acc[idx].total = MAX_HIST_PER_TF - 1;
                g_acc[idx].hits  = (int)MathRound(rate * g_acc[idx].total);
            }
            g_acc[idx].hits  += (hit ? 1 : 0);
            g_acc[idx].total += 1;
        }

        changed = true;  // evaluated; do not copy to new list
    }

    g_pending_count = new_cnt;
    if(changed) SavePredHistory();
}

//==================================================================
//  RECORD NEW PREDICTION  (no-op if last_updated_utc unchanged)
//==================================================================

void RecordNewPrediction()
{
    if(!g_ml.valid)                               return;
    if(g_ml.last_updated_utc == 0)                return;
    if(g_ml.last_updated_utc == g_last_signal_ts) return;

    g_last_signal_ts = g_ml.last_updated_utc;

    double entry = SymbolInfoDouble(Symbol(), SYMBOL_BID);
    if(entry <= 0.0) return;

    if(ArraySize(g_pending) < MAX_PENDING)
        ArrayResize(g_pending, MAX_PENDING);

    long   now      = (long)TimeCurrent();
    double chgs[]   = {g_ml.chg_1H, g_ml.chg_4H, g_ml.chg_1D};
    string tfs[]    = {"1H","4H","1D"};
    long   tfsecs[] = {3600, 14400, 86400};

    bool added = false;
    for(int i = 0; i < 3; i++)
    {
        if(MathAbs(chgs[i]) < 0.0001) continue;   // flat prediction -- skip

        long eval_time = g_ml.last_updated_utc + tfsecs[i];
        if(eval_time <= now) continue;             // window already elapsed

        // FIFO: drop oldest when full
        if(g_pending_count >= MAX_PENDING)
        {
            for(int k = 0; k < g_pending_count - 1; k++)
                g_pending[k] = g_pending[k + 1];
            g_pending_count--;
        }

        g_pending[g_pending_count].tf           = tfs[i];
        g_pending[g_pending_count].pred_time    = g_ml.last_updated_utc;
        g_pending[g_pending_count].entry_price  = entry;
        g_pending[g_pending_count].pred_chg_pct = chgs[i];
        g_pending[g_pending_count].eval_time    = eval_time;
        g_pending_count++;
        added = true;
    }

    if(added) SavePredHistory();
}

//==================================================================
//  VISUAL HELPERS
//==================================================================
color ScoreClr(const double score)
{
    if(score >  0.25) return InpBullColor;
    if(score < -0.25) return InpBearColor;
    return InpNeutColor;
}

string ScoreArrow(const double score)
{
    if(score >  0.04) return CH_UP;
    if(score < -0.04) return CH_DN;
    return CH_DASH;
}

string ScoreTag(const double score)
{
    if(score >  0.15) return "BULL";
    if(score < -0.15) return "BEAR";
    return "NEUT";
}

string ScoreBar(const double score)
{
    int half  = BAR_W / 2;
    double sc = MathMax(-1.0, MathMin(1.0, score));
    int rfill = (int)MathRound( sc * half);
    int lfill = (int)MathRound(-sc * half);

    string bar = "";
    for(int i = -half; i < half; i++)
    {
        if(i < 0)
            bar += ((-i) <= lfill && lfill > 0) ? CH_FULL : CH_EMPTY;
        else
            bar += (i < rfill && rfill > 0) ? CH_FULL : CH_EMPTY;
    }
    return bar;
}

string ConfBar(const double conf, const int width = 8)
{
    double c = MathMax(0.0, MathMin(1.0, conf));
    int    f = (int)MathRound(c * width);
    string bar = "";
    for(int i = 0; i < f; i++)     bar += CH_FULL;
    for(int i = f; i < width; i++) bar += CH_EMPTY;
    return bar;
}

string FmtScore(const double v)
{
    return (v >= 0 ? "+" : "") + DoubleToString(v, 2);
}

string FmtPct(const double v)
{
    return (v >= 0 ? "+" : "") + DoubleToString(v, 3) + "%";
}

string Pad(const string s, const int width)
{
    int len = StringLen(s);
    if(len >= width) return StringSubstr(s, 0, width);
    string r = s;
    for(int i = len; i < width; i++) r += " ";
    return r;
}

//==================================================================
//  CHART OBJECT WRAPPERS
//==================================================================
string N(const string id) { return PFX + id; }

void MkRect(const string id,
            const int x, const int y, const int w, const int h,
            const color bg, const color border = clrNONE)
{
    string n = N(id);
    if(ObjectFind(0, n) < 0)
        ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);

    ObjectSetInteger(0, n, OBJPROP_XDISTANCE,  x);
    ObjectSetInteger(0, n, OBJPROP_YDISTANCE,  y);
    ObjectSetInteger(0, n, OBJPROP_XSIZE,      w);
    ObjectSetInteger(0, n, OBJPROP_YSIZE,      h);
    ObjectSetInteger(0, n, OBJPROP_BGCOLOR,    bg);
    ObjectSetInteger(0, n, OBJPROP_CORNER,     CORNER_LEFT_UPPER);
    ObjectSetInteger(0, n, OBJPROP_BACK,       false);
    ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
    ObjectSetInteger(0, n, OBJPROP_HIDDEN,     true);
    ObjectSetInteger(0, n, OBJPROP_ZORDER,     0);

    if(border != clrNONE)
    {
        ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE,  BORDER_FLAT);
        ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, border);
    }
    else
        ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
}

void MkSep(const string id, const int x, const int y, const int w)
{
    MkRect(id, x, y, w, 1, C'30,45,65');
}

void MkLbl(const string id,
           const int x, const int y,
           const string text,
           const color clr,
           const int fsize = -1,
           const bool bold = false)
{
    int fs = (fsize < 0) ? InpFontSize : fsize;
    string n = N(id);
    if(ObjectFind(0, n) < 0)
        ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);

    ObjectSetInteger(0, n, OBJPROP_XDISTANCE,  x);
    ObjectSetInteger(0, n, OBJPROP_YDISTANCE,  y);
    ObjectSetString( 0, n, OBJPROP_TEXT,       text);
    ObjectSetString( 0, n, OBJPROP_FONT,       bold ? "Consolas Bold" : "Consolas");
    ObjectSetInteger(0, n, OBJPROP_FONTSIZE,   fs);
    ObjectSetInteger(0, n, OBJPROP_COLOR,      clr);
    ObjectSetInteger(0, n, OBJPROP_CORNER,     CORNER_LEFT_UPPER);
    ObjectSetInteger(0, n, OBJPROP_ANCHOR,     ANCHOR_LEFT_UPPER);
    ObjectSetInteger(0, n, OBJPROP_BACK,       false);
    ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
    ObjectSetInteger(0, n, OBJPROP_HIDDEN,     true);
    ObjectSetInteger(0, n, OBJPROP_ZORDER,     1);
}

void UpdLbl(const string id, const string text, const color clr = clrNONE)
{
    string n = N(id);
    if(ObjectFind(0, n) < 0) return;
    ObjectSetString(0, n, OBJPROP_TEXT, text);
    if(clr != clrNONE) ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
}

void DeleteAll()
{
    for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
    {
        string name = ObjectName(0, i, 0, -1);
        if(StringFind(name, PFX) == 0)
            ObjectDelete(0, name);
    }
}

//==================================================================
//  LAYOUT COMPUTATION
//==================================================================
void ComputeLayout()
{
    int rh = InpFontSize + 7 + InpRowSpacing;
    int M  = InpInnerMargin;
    int S  = 2;

    g_rh = rh;

    int pair_rows = (g_pair_count > 0) ? g_pair_count : MAX_PAIRS;

    g_shHdr   = rh + M;
    g_shSent  = M + rh + 3*rh + M;
    g_shML    = InpShowML   ? (M + rh + 4*rh + M) : 0;
    g_shPairs = InpShowPairs? (M + rh + pair_rows*rh + M) : 0;
    g_shCCY   = InpShowCCY  ? (M + rh + 2*rh + rh/2 + M) : 0;
    g_shFtr   = rh + M;

    int y = InpPanelY;
    g_yHdr   = y;  y += g_shHdr + S;
    g_ySent  = y;  y += g_shSent + S;
    g_yML    = y;  if(InpShowML)    y += g_shML    + S;
    g_yPairs = y;  if(InpShowPairs) y += g_shPairs + S;
    g_yCCY   = y;  if(InpShowCCY)  y += g_shCCY   + S;
    g_yFtr   = y;  y += g_shFtr;
    g_panel_h= y - InpPanelY;
}

//==================================================================
//  CREATE ALL CHART OBJECTS
//==================================================================
void CreateObjects()
{
    int x  = InpPanelX;
    int w  = InpPanelWidth;
    int rh = g_rh;
    int M  = InpInnerMargin;
    int fs = InpFontSize;
    int sm = fs - 1;

    // Column offsets scaled proportionally (base design = 318 px wide)
    double sc = w / 318.0;
    int cA = x + (int)MathRound(  8 * sc);  // labels
    int cB = x + (int)MathRound( 70 * sc);  // main data / bar
    int cC = x + (int)MathRound(152 * sc);  // value
    int cD = x + (int)MathRound(198 * sc);  // direction / std
    int cE = x + (int)MathRound(248 * sc);  // confidence
    int cF = x + (int)MathRound(275 * sc);  // accuracy column (NEW)

    // -- Outer panel ------------------------------------------------
    MkRect("BG", x, InpPanelY, w, g_panel_h, InpBgColor, C'28,44,62');

    // == HEADER =====================================================
    {
        int y = g_yHdr;
        MkRect("HDR_BG",  x,    y, w,  g_shHdr, InpHdrColor);
        MkRect("HDR_ACC", x,    y, 3,  g_shHdr, InpAccentColor);
        MkLbl("HDR_LOGO", x+8,  y+M/2+1, CH_BULLET+" FOREX SENTIMENT",
              InpAccentColor, fs+1, true);
        MkLbl("HDR_SYM",  x+w/2-16, y+M/2+1, "----------", InpDimColor, fs, false);
        MkLbl("HDR_TIME", x+w-90,   y+M/2+1, "--:-- UTC",  InpTextColor, sm);
    }
    MkSep("SEP_HDR", x, g_yHdr + g_shHdr, w);

    // == NEWS SENTIMENT (current symbol) ============================
    {
        int y  = g_ySent;
        int y2;
        MkRect("SEN_BG",  x,  y, w, g_shSent, InpCardColor);
        MkLbl("SEN_HEAD", cA, y+M, "NEWS SENTIMENT", InpAccentColor, sm, true);

        y2 = y + M + rh;
        MkLbl("SEN_BL",   cA, y2, "Score  ", InpDimColor, sm);
        MkLbl("SEN_BAR",  cB, y2, ScoreBar(0.0), InpNeutColor, fs);
        MkLbl("SEN_SCR",  cC, y2, "------", InpDimColor, fs);
        MkLbl("SEN_DIR",  cD, y2, "----------", InpNeutColor, fs, true);

        y2 += rh;
        MkLbl("SEN_CL",   cA, y2, "Conf   ", InpDimColor, sm);
        MkLbl("SEN_CBAR", cB, y2, ConfBar(0.0, 8), InpNeutColor, fs);
        MkLbl("SEN_CVAL", cC, y2, "------", InpDimColor, fs);

        y2 += rh;
        MkLbl("SEN_INFO", cA, y2, "No data  --  start python main.py", InpDimColor, sm-1);
    }
    MkSep("SEP_SEN", x, g_ySent + g_shSent, w);

    // == ML PREDICTIONS =============================================
    if(InpShowML)
    {
        int y  = g_yML;
        int y2;
        MkRect("ML_BG",    x,  y, w, g_shML, InpCardColor);
        MkLbl("ML_HEAD",   cA, y+M, "ML PREDICTIONS", InpAccentColor, sm, true);
        MkLbl("ML_REGIME", x+w/2, y+M, "", InpDimColor, sm-1);

        // Column headers
        int cBx = x + (int)MathRound(112 * sc);   // predicted price column
        MkLbl("ML_H_CHG", cB,  y+M, "PRED",           InpDimColor, sm-2);
        MkLbl("ML_H_PX",  cBx, y+M, "TARGET PRICE",   InpDimColor, sm-2);
        MkLbl("ML_H_BAR", cC,  y+M, "CONF (adapted)", InpDimColor, sm-2);
        MkLbl("ML_H_STD", cD,  y+M, "STD",            InpDimColor, sm-2);
        if(InpShowAccuracy)
            MkLbl("ML_H_ACC", cF, y+M, "ACC [HITS/TOTAL]", InpDimColor, sm-2);

        string tfs[] = {"1H","4H","1D"};
        for(int i = 0; i < 3; i++)
        {
            y2 = y + M + rh + i*rh;
            MkLbl("ML_"+tfs[i]+"_TF",  cA,    y2, tfs[i], InpDimColor, sm, true);
            MkLbl("ML_"+tfs[i]+"_ARR", cA+24, y2, CH_DASH, InpNeutColor, sm);
            MkLbl("ML_"+tfs[i]+"_CHG", cB,    y2, "----------", InpNeutColor, fs);
            MkLbl("ML_"+tfs[i]+"_PX",  cBx,   y2, "----------", InpDimColor,  fs);
            MkLbl("ML_"+tfs[i]+"_BAR", cC,    y2, ConfBar(0.0, 8), InpNeutColor, fs);
            MkLbl("ML_"+tfs[i]+"_STD", cD,    y2, "s ------", InpDimColor, sm-1);
            if(InpShowAccuracy)
                MkLbl("ML_"+tfs[i]+"_ACC", cF, y2, "[-- / 0]", InpDimColor, sm-1);
        }

        y2 = y + M + 4*rh;
        MkLbl("ML_FTR", cA, y2, "Awaiting prediction data...", InpDimColor, sm-1);
        MkSep("SEP_ML", x, g_yML + g_shML, w);
    }

    // == ALL PAIRS TABLE ============================================
    if(InpShowPairs)
    {
        int y = g_yPairs;
        MkRect("PAR_BG",  x,  y, w, g_shPairs, InpCardColor);
        MkLbl("PAR_HEAD", cA, y+M, "ALL PAIRS", InpAccentColor, sm, true);
        MkLbl("PAR_H1",   cB, y+M, "SCORE BAR", InpDimColor, sm-2);
        MkLbl("PAR_H2",   cC, y+M, "SCORE",     InpDimColor, sm-2);
        MkLbl("PAR_H3",   cD, y+M, "DIR",       InpDimColor, sm-2);
        MkLbl("PAR_H4",   cE, y+M, "CONF",      InpDimColor, sm-2);

        for(int i = 0; i < MAX_PAIRS; i++)
        {
            int y2 = y + M + rh + i*rh;
            string id = "P"+IntegerToString(i);
            MkLbl(id+"_SYM", cA, y2, "------", InpDimColor, sm, true);
            MkLbl(id+"_BAR", cB, y2, ScoreBar(0.0), InpNeutColor, fs);
            MkLbl(id+"_SCR", cC, y2, "------", InpDimColor, fs);
            MkLbl(id+"_DIR", cD, y2, "----",   InpNeutColor, sm, true);
            MkLbl(id+"_CON", cE, y2, "----",   InpDimColor, sm-1);
        }
        MkSep("SEP_PAR", x, g_yPairs + g_shPairs, w);
    }

    // == CURRENCY STRENGTH ==========================================
    if(InpShowCCY)
    {
        int y  = g_yCCY;
        int cw = (w - (cA - x) * 2) / 4;
        MkRect("CCY_BG",  x,  y, w, g_shCCY, InpCardColor);
        MkLbl("CCY_HEAD", cA, y+M, "CURRENCY STRENGTH", InpAccentColor, sm, true);

        string ccys[] = {"USD","EUR","GBP","JPY","AUD","CAD","NZD","CHF"};
        for(int i = 0; i < 8; i++)
        {
            int col = i % 4;
            int row = i / 4;
            int cx  = x + 8 + col*cw;
            int cy  = y + M + rh + row*rh;
            MkLbl("CCY_"+ccys[i]+"_N", cx, cy,        ccys[i]+" -", InpDimColor, sm, true);
            MkLbl("CCY_"+ccys[i]+"_V", cx, cy+rh/2+1, "------",     InpDimColor, sm-1);
        }
        MkSep("SEP_CCY", x, g_yCCY + g_shCCY, w);
    }

    // == FOOTER =====================================================
    {
        int y = g_yFtr;
        MkRect("FTR_BG",  x,   y, w, g_shFtr, C'8,12,18');
        MkRect("FTR_ACC", x,   y, 3, g_shFtr, InpDimColor);
        MkLbl("FTR_MSG",  x+8, y+M/2, CH_BULLET+" Loading data...", InpDimColor, sm-1);
        MkLbl("FTR_NEXT", x+w-80, y+M/2, "", InpDimColor, sm-2);
    }

    ChartRedraw(0);
}

//==================================================================
//  PREDICTION PRICE LINES  (drawn on the main price chart)
//
//  For each pending record one horizontal line is drawn from
//  pred_time to eval_time at the predicted price level, plus a
//  diagonal connector from entry_price to predicted_price and a
//  text label at the eval end showing TF / pct / absolute price.
//
//  Object naming (all under PFX so DeleteAll() cleans them up):
//    FSI_PRD_{i}_L  -- horizontal target level line
//    FSI_PRD_{i}_E  -- entry connector (entry_price -> predicted)
//    FSI_PRD_{i}_T  -- text label at eval_time
//==================================================================

void DeletePredictionLines()
{
    // Prefix search handled by DeleteAll(); here we also expose a
    // targeted delete so callers can refresh lines without wiping
    // the whole panel.
    for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
    {
        string nm = ObjectName(0, i, 0, -1);
        if(StringFind(nm, PFX + "PRD_") == 0)
            ObjectDelete(0, nm);
    }
}

void UpdatePredictionLines()
{
    DeletePredictionLines();

    if(!InpShowML || !InpShowPredLines || g_pending_count == 0)
        return;

    // Line style and width per timeframe index (0=1H, 1=4H, 2=1D)
    int styles[] = {STYLE_DOT,  STYLE_DASH,  STYLE_SOLID};
    int widths[] = {1, 1, 2};

    for(int i = 0; i < g_pending_count; i++)
    {
        double entry     = g_pending[i].entry_price;
        double pct       = g_pending[i].pred_chg_pct;
        double predicted = entry * (1.0 + pct / 100.0);
        bool   bull      = (pct > 0.0);
        color  clr       = bull ? InpBullColor : InpBearColor;
        int    tf_i      = TFIdx(g_pending[i].tf);
        if(tf_i < 0) tf_i = 0;

        datetime t_pred = (datetime)g_pending[i].pred_time;
        datetime t_eval = (datetime)g_pending[i].eval_time;

        string base = PFX + "PRD_" + IntegerToString(i);

        // ── Horizontal target line: pred_time → eval_time at predicted price ─
        string ln = base + "_L";
        if(ObjectFind(0, ln) < 0)
            ObjectCreate(0, ln, OBJ_TREND, 0,
                         t_pred, predicted, t_eval, predicted);
        else
        {
            ObjectSetInteger(0, ln, OBJPROP_TIME,  0, t_pred);
            ObjectSetDouble (0, ln, OBJPROP_PRICE, 0, predicted);
            ObjectSetInteger(0, ln, OBJPROP_TIME,  1, t_eval);
            ObjectSetDouble (0, ln, OBJPROP_PRICE, 1, predicted);
        }
        ObjectSetInteger(0, ln, OBJPROP_COLOR,     clr);
        ObjectSetInteger(0, ln, OBJPROP_STYLE,     styles[tf_i]);
        ObjectSetInteger(0, ln, OBJPROP_WIDTH,     widths[tf_i]);
        ObjectSetInteger(0, ln, OBJPROP_RAY_RIGHT, false);
        ObjectSetInteger(0, ln, OBJPROP_RAY_LEFT,  false);
        ObjectSetInteger(0, ln, OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, ln, OBJPROP_HIDDEN,     true);
        ObjectSetInteger(0, ln, OBJPROP_BACK,       true);   // render behind candles

        // ── Entry connector: diagonal from entry_price to predicted at pred_time ─
        // Anchored just one bar to the right of pred_time so it's visible.
        string en = base + "_E";
        int bar_secs = PeriodSeconds(PERIOD_CURRENT);
        datetime t_conn = t_pred + (datetime)(bar_secs * 3);
        if(t_conn > t_eval) t_conn = t_eval;

        if(ObjectFind(0, en) < 0)
            ObjectCreate(0, en, OBJ_TREND, 0,
                         t_pred, entry, t_conn, predicted);
        else
        {
            ObjectSetInteger(0, en, OBJPROP_TIME,  0, t_pred);
            ObjectSetDouble (0, en, OBJPROP_PRICE, 0, entry);
            ObjectSetInteger(0, en, OBJPROP_TIME,  1, t_conn);
            ObjectSetDouble (0, en, OBJPROP_PRICE, 1, predicted);
        }
        ObjectSetInteger(0, en, OBJPROP_COLOR,     clr);
        ObjectSetInteger(0, en, OBJPROP_STYLE,     STYLE_DOT);
        ObjectSetInteger(0, en, OBJPROP_WIDTH,     1);
        ObjectSetInteger(0, en, OBJPROP_RAY_RIGHT, false);
        ObjectSetInteger(0, en, OBJPROP_RAY_LEFT,  false);
        ObjectSetInteger(0, en, OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, en, OBJPROP_HIDDEN,     true);
        ObjectSetInteger(0, en, OBJPROP_BACK,       true);

        // ── Text label at eval_time showing TF + pct + absolute price ─
        // Anchor above line for bull, below for bear so it doesn't overlap.
        string tx = base + "_T";
        int    digit = (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);
        string lbl_text = g_pending[i].tf + "  " +
                          (bull ? "+" : "") + DoubleToString(pct, 3) + "%  " +
                          DoubleToString(predicted, digit);

        if(ObjectFind(0, tx) < 0)
            ObjectCreate(0, tx, OBJ_TEXT, 0, t_eval, predicted);
        else
        {
            ObjectSetInteger(0, tx, OBJPROP_TIME,  0, t_eval);
            ObjectSetDouble (0, tx, OBJPROP_PRICE, 0, predicted);
        }
        ObjectSetString (0, tx, OBJPROP_TEXT,      lbl_text);
        ObjectSetString (0, tx, OBJPROP_FONT,      "Consolas");
        ObjectSetInteger(0, tx, OBJPROP_FONTSIZE,  InpFontSize - 2);
        ObjectSetInteger(0, tx, OBJPROP_COLOR,     clr);
        // Anchor: bull = bottom (text sits above level), bear = top (below level)
        ObjectSetInteger(0, tx, OBJPROP_ANCHOR,    bull ? ANCHOR_LEFT_LOWER : ANCHOR_LEFT_UPPER);
        ObjectSetInteger(0, tx, OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, tx, OBJPROP_HIDDEN,     true);
        ObjectSetInteger(0, tx, OBJPROP_BACK,       false);
    }

    ChartRedraw(0);
}

//==================================================================
//  UPDATE ALL OBJECTS  (called every refresh cycle)
//==================================================================
void UpdateObjects()
{
    int x  = InpPanelX;
    int w  = InpPanelWidth;
    int rh = g_rh;
    int M  = InpInnerMargin;
    int fs = InpFontSize;
    int sm = fs - 1;

    double sc = w / 318.0;
    int cA = x + (int)MathRound(  8 * sc);
    int cB = x + (int)MathRound( 70 * sc);
    int cBx= x + (int)MathRound(112 * sc);   // predicted price
    int cC = x + (int)MathRound(152 * sc);
    int cD = x + (int)MathRound(198 * sc);
    int cE = x + (int)MathRound(248 * sc);
    int cF = x + (int)MathRound(275 * sc);

    MkRect("BG", x, InpPanelY, w, g_panel_h, InpBgColor, C'28,44,62');
    if(InpShowPairs)
        MkRect("PAR_BG", x, g_yPairs, w, g_shPairs, InpCardColor);

    // -- HEADER ----------------------------------------------------
    UpdLbl("HDR_SYM", "  " + CleanSymbol());
    string ts = "";
    if(StringLen(g_sent_ts) >= 16)
        ts = StringSubstr(g_sent_ts, 11, 5) + " UTC";
    UpdLbl("HDR_TIME", ts == "" ? "--:-- UTC" : ts);

    // -- CURRENT SYMBOL SENTIMENT ----------------------------------
    int pidx = FindCurrentPair();
    if(g_data_ok && pidx >= 0)
    {
        TSentPair p  = g_pairs[pidx];
        color c      = ScoreClr(p.score);
        string dir   = ScoreTag(p.score) + " " + ScoreArrow(p.score);

        UpdLbl("SEN_BAR",  ScoreBar(p.score), c);
        UpdLbl("SEN_SCR",  " " + FmtScore(p.score), c);
        UpdLbl("SEN_DIR",  dir, c);
        UpdLbl("SEN_CBAR", ConfBar(p.confidence, 8), c);
        UpdLbl("SEN_CVAL", " " + DoubleToString(p.confidence, 2), InpDimColor);

        int total_n = 0;
        for(int i = 0; i < g_ccy_count; i++) total_n += g_ccys[i].n;
        UpdLbl("SEN_INFO",
               IntegerToString(g_pair_count)+" pairs  "+
               IntegerToString(g_ccy_count) +" currencies  "+
               IntegerToString(total_n)      +" article signals",
               InpDimColor);
    }
    else
    {
        string msg = g_data_ok
                     ? (CleanSymbol() + " not in sentiment data")
                     : "Start python main.py to generate data";

        UpdLbl("SEN_BAR",  ScoreBar(0.0), InpDimColor);
        UpdLbl("SEN_SCR",  "  N/A", InpDimColor);
        UpdLbl("SEN_DIR",  msg, InpDimColor);
        UpdLbl("SEN_CBAR", ConfBar(0.0, 8), InpDimColor);
        UpdLbl("SEN_CVAL", "", InpDimColor);
        UpdLbl("SEN_INFO", "Pairs found: " + IntegerToString(g_pair_count), InpDimColor);
    }

    // -- ML PREDICTIONS --------------------------------------------
    if(InpShowML)
    {
        if(g_ml.valid)
        {
            // Capitalise regime string
            string reg = g_ml.regime;
            if(StringLen(reg) > 0 &&
               StringGetCharacter(reg,0) >= 'a' &&
               StringGetCharacter(reg,0) <= 'z')
            {
                string first = ShortToString((ushort)(StringGetCharacter(reg,0) - 32));
                reg = first + StringSubstr(reg, 1);
            }
            UpdLbl("ML_REGIME", "  [" + reg + "]", InpDimColor);

            double chgs[] = {g_ml.chg_1H, g_ml.chg_4H, g_ml.chg_1D};
            double stds[] = {g_ml.std_1H, g_ml.std_4H, g_ml.std_1D};
            string tfs[]  = {"1H","4H","1D"};

            double bid   = SymbolInfoDouble(Symbol(), SYMBOL_BID);
            int    digit = (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);

            for(int i = 0; i < 3; i++)
            {
                color  c   = ScoreClr(chgs[i] / 2.5);
                string arr = (chgs[i] >= 0) ? CH_UP : CH_DN;

                // Predicted absolute price from current bid
                double target = (bid > 0.0 && MathAbs(chgs[i]) > 0.0001)
                                ? bid * (1.0 + chgs[i] / 100.0)
                                : 0.0;
                string px_txt = (target > 0.0)
                                ? DoubleToString(target, digit)
                                : "------";

                // Raw confidence proxy from ensemble std deviation
                double raw_conf = MathMax(0.0, 1.0 - MathMin(1.0, stds[i] * 150.0));

                // Scale by rolling accuracy (identity until MIN_ACC_SAMPLES reached)
                double adapted = AdaptedConf(raw_conf, i);

                // Bar turns amber when accuracy has materially discounted confidence
                color bar_clr = c;
                if(AccuracyRate(i) >= 0.0 && adapted < raw_conf * 0.75)
                    bar_clr = C'245,158,11';  // amber = accuracy discount active

                UpdLbl("ML_"+tfs[i]+"_ARR", arr, c);
                UpdLbl("ML_"+tfs[i]+"_CHG", " " + FmtPct(chgs[i]), c);
                UpdLbl("ML_"+tfs[i]+"_PX",  " " + px_txt, c);
                UpdLbl("ML_"+tfs[i]+"_BAR", ConfBar(adapted, 8), bar_clr);
                UpdLbl("ML_"+tfs[i]+"_STD",
                       "  s " + DoubleToString(stds[i], 4), InpDimColor);

                if(InpShowAccuracy)
                    UpdLbl("ML_"+tfs[i]+"_ACC",
                           AccuracyLabel(i), AccuracyColor(i));
            }

            // Footer: signal status + pending eval count
            string pend_str = (g_pending_count > 0)
                ? ("  |  " + IntegerToString(g_pending_count) + " pending eval")
                : "";

            string ftr_txt;
            color  ftr_clr;
            if(g_ml.trade_allowed)
            {
                ftr_txt = CH_BULLET + " SIGNAL ACTIVE   floor " +
                          DoubleToString(g_ml.confidence_floor, 3) + "%" + pend_str;
                ftr_clr = InpBullColor;
            }
            else
            {
                string reason = (g_ml.veto_reason != "")
                                ? g_ml.veto_reason : "signal blocked";
                ftr_txt = CH_CROSS + " VETO: " + reason + pend_str;
                ftr_clr = InpBearColor;
            }
            UpdLbl("ML_FTR", ftr_txt, ftr_clr);
        }
        else
        {
            UpdLbl("ML_REGIME", "  [no data]", InpDimColor);
            string tfs[] = {"1H","4H","1D"};
            for(int i = 0; i < 3; i++)
            {
                UpdLbl("ML_"+tfs[i]+"_ARR", CH_DASH, InpDimColor);
                UpdLbl("ML_"+tfs[i]+"_CHG", "-------------", InpDimColor);
                UpdLbl("ML_"+tfs[i]+"_PX",  "------",        InpDimColor);
                UpdLbl("ML_"+tfs[i]+"_BAR", ConfBar(0.0, 8), InpDimColor);
                UpdLbl("ML_"+tfs[i]+"_STD", "", InpDimColor);
                if(InpShowAccuracy)
                    UpdLbl("ML_"+tfs[i]+"_ACC",
                           AccuracyLabel(i), AccuracyColor(i));
            }
            UpdLbl("ML_FTR",
                   "Run:  unified_predictor_v9.py predict-multitf " + CleanSymbol(),
                   InpDimColor);
        }
    }

    // -- ALL PAIRS TABLE -------------------------------------------
    if(InpShowPairs)
    {
        string cur = CleanSymbol();
        for(int i = 0; i < MAX_PAIRS; i++)
        {
            string id = "P" + IntegerToString(i);
            if(i < g_pair_count)
            {
                TSentPair p  = g_pairs[i];
                bool is_cur  = (p.pair == cur);
                color c      = ScoreClr(p.score);
                color sym_c  = is_cur ? InpAccentColor : InpTextColor;

                UpdLbl(id+"_SYM", (is_cur ? CH_RIGHT : " ") + p.pair, sym_c);
                UpdLbl(id+"_BAR", ScoreBar(p.score), c);
                UpdLbl(id+"_SCR", " " + FmtScore(p.score), c);
                UpdLbl(id+"_DIR", " " + ScoreTag(p.score), c);
                UpdLbl(id+"_CON", " " + DoubleToString(p.confidence, 2), InpDimColor);
            }
            else
            {
                UpdLbl(id+"_SYM", "", InpDimColor);
                UpdLbl(id+"_BAR", "", InpDimColor);
                UpdLbl(id+"_SCR", "", InpDimColor);
                UpdLbl(id+"_DIR", "", InpDimColor);
                UpdLbl(id+"_CON", "", InpDimColor);
            }
        }
    }

    // -- CURRENCY STRENGTH -----------------------------------------
    if(InpShowCCY)
    {
        string known[] = {"USD","EUR","GBP","JPY","AUD","CAD","NZD","CHF"};
        for(int i = 0; i < 8; i++)
        {
            bool found = false;
            for(int j = 0; j < g_ccy_count; j++)
            {
                if(g_ccys[j].ccy == known[i])
                {
                    color  c   = ScoreClr(g_ccys[j].score);
                    string arr = (g_ccys[j].score >  0.04) ? CH_UP  :
                                 (g_ccys[j].score < -0.04) ? CH_DN  : CH_DASH;
                    UpdLbl("CCY_"+known[i]+"_N", known[i]+arr, c);
                    UpdLbl("CCY_"+known[i]+"_V", FmtScore(g_ccys[j].score), c);
                    found = true;
                    break;
                }
            }
            if(!found)
            {
                UpdLbl("CCY_"+known[i]+"_N", known[i]+" -", InpDimColor);
                UpdLbl("CCY_"+known[i]+"_V", "  N/A",       InpDimColor);
            }
        }
    }

    // -- FOOTER ----------------------------------------------------
    {
        bool   stale    = false;
        long   age_secs = 0;
        string ftr_txt;
        color  ftr_clr;

        if(g_data_ok && g_last_read > 0)
        {
            age_secs = (long)(TimeCurrent() - g_last_read);
            stale    = (age_secs > 900);
        }

        if(!g_data_ok)
        {
            ftr_txt = CH_WARN + " Waiting for data  (forex_sentiment.json not found)";
            ftr_clr = InpBearColor;
        }
        else if(stale)
        {
            ftr_txt = CH_WARN + " STALE -- last read " +
                      IntegerToString((int)(age_secs / 60)) + " min ago";
            ftr_clr = C'245,158,11';
        }
        else
        {
            ftr_txt = CH_BULLET + " LIVE   Updated " +
                      TimeToString(g_last_read, TIME_MINUTES) + " (server)";
            ftr_clr = InpAccentColor;
        }

        UpdLbl("FTR_MSG",  ftr_txt, ftr_clr);
        UpdLbl("FTR_NEXT", "o " + IntegerToString(InpRefreshSec) + "s", InpDimColor);
    }

    // -- Predicted price levels on chart ---------------------------
    UpdatePredictionLines();

    ChartRedraw(0);
}

//==================================================================
//  DATA LOADER
//==================================================================
void LoadData()
{
    // -- Sentiment -------------------------------------------------
    string sent_json = ReadFile("forex_sentiment.json");
    if(StringLen(sent_json) > 15)
    {
        g_data_ok = ParseSentiment(sent_json);
        if(g_data_ok) g_last_read = TimeCurrent();
    }
    else
        g_data_ok = false;

    // -- ML signal -------------------------------------------------
    if(InpShowML)
    {
        string ml_file = CleanSymbol() + "_ea_signal.json";
        string ml_json = ReadFile(ml_file);
        if(!ParseMlSignal(ml_json))
            ZeroMemory(g_ml);
    }

    // -- Accuracy tracking -----------------------------------------
    // Evaluate any pending records whose window has expired, then
    // check for a new prediction set in the updated signal file.
    EvaluatePending();
    RecordNewPrediction();
}

//==================================================================
//  INDICATOR ENTRY POINTS
//==================================================================
int OnInit()
{
    DeleteAll();

    // Load persisted accuracy history before calling LoadData so that
    // RecordNewPrediction() can correctly compare g_last_signal_ts.
    LoadPredHistory();

    LoadData();
    ComputeLayout();
    CreateObjects();
    UpdateObjects();

    EventSetTimer(MathMax(5, InpRefreshSec));
    Comment("GGTH Forex Sentiment Indicator v1.10 -- active on " + CleanSymbol());
    return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
    EventKillTimer();
    DeleteAll();
    Comment("");
    ChartRedraw(0);
}

int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double   &open[],
                const double   &high[],
                const double   &low[],
                const double   &close[],
                const long     &tick_volume[],
                const long     &volume[],
                const int      &spread[])
{
    return rates_total;
}

void OnTimer()
{
    int prev_pair_count = g_pair_count;
    LoadData();
    if(g_pair_count != prev_pair_count)
    {
        DeleteAll();
        ComputeLayout();
        CreateObjects();
    }
    UpdateObjects();
}

void OnChartEvent(const int     id,
                  const long   &lparam,
                  const double &dparam,
                  const string &sparam)
{
    if(id == CHARTEVENT_CHART_CHANGE)
    {
        DeleteAll();
        ComputeLayout();
        CreateObjects();
        UpdateObjects();
    }
}
