//+------------------------------------------------------------------+
//|  FX_Cyber_HUD_Matrix_v13_AutoTrader.mq5                          |
//|  Auto-trade EA from Pine indicator                              |
//|  "FX Cyber HUD Matrix v13 - Advanced Stop Edition"              |
//+------------------------------------------------------------------+
#property copyright "Cyber HUD Matrix v13 -> MQL5"
#property version   "3.21"
#property description "FX Cyber M1 Scalper - auto trading EA from the Cyber HUD Matrix v13 logic."
#property description "Always trades M1. Draws BUY/SELL arrows on the chart like the indicator."
#property description "Includes an on-chart stats table (winrate, daily / monthly profit)."

#include <Trade\Trade.mqh>

//--- entry modes ---------------------------------------------------
enum ENUM_CYB_ENTRY
{
   CYB_BREAKOUT = 0,   // Breakout stop order
   CYB_PULLBACK = 1,   // Pullback limit order
   CYB_MARKET   = 2    // Market order at next bar
};

enum ENUM_CYB_SIGNAL
{
   CYB_SIGNAL_STRICT = 0,  // Strict (original HUD rules: rare signals)
   CYB_SIGNAL_AUTO   = 1   // Auto scalp (trend + momentum: many entries)
};

//--- inputs (same meaning as the Pine inputs) ----------------------
input group "=== 1. Algorithm tuning ==="
input double InpImpulseMult   = 0.9;     // Impulse sensitivity (x ATR)
input int    InpProbTrigger   = 45;      // Min continuation probability (%)
input int    InpMaxExpiration = 10;      // Pending order expiration (bars)

input group "=== 2. Stochastic trigger ==="
input int    InpStochK        = 8;       // %K period
input int    InpStochD        = 3;       // %D smoothing
input int    InpStochSmooth   = 3;       // %K slowing

input group "=== 3. Volatility & filters ==="
input double InpChopThreshold = 0.5;     // ATR ratio chop threshold
input int    InpAdxLevel      = 12;      // ADX threshold

input group "=== 4. Entry & exits ==="
input ENUM_CYB_SIGNAL InpSignalMode = CYB_SIGNAL_AUTO; // Signal mode (Auto = auto buy/sell often)
input bool   InpFallbackMarket = true;   // Use market order if pending order fails
input ENUM_CYB_ENTRY InpEntryMode = CYB_BREAKOUT; // Entry mode
input bool   InpFade          = false;   // Fade: trade against the signal
input double InpBreakoutATR   = 0.1;     // Breakout offset (x ATR)
input double InpPullbackATR   = 0.8;     // Pullback offset (x ATR)
input double InpSLatr         = 3.0;     // Take profit distance (x ATR) -> dipakai untuk TP setelah swap
input double InpTPatr         = 0.5;     // Stop loss distance (x ATR) -> dipakai untuk SL setelah swap
input bool   InpUsePaExits    = false;   // Use PA exits (wick/stoch/pivot/chop)

input group "=== 5. Trading ==="
input double InpLots          = 0.01;    // Lot size
input int    InpSlippage      = 20;      // Slippage (points)
input ulong  InpMagic         = 202613;  // Magic number
input bool   InpShowComment   = false;   // Show status text on chart
input bool   InpShowTable     = true;    // Show stats table on chart
input int    InpTableX        = 10;      // Table X position
input int    InpTableY        = 20;      // Table Y position

input group "=== 6. Chart display ==="
input ENUM_TIMEFRAMES InpSignalTF = PERIOD_M1; // Signal timeframe (M1 scalping)
input bool   InpShowArrows    = true;    // Draw BUY / SELL arrows on signals
input color  InpArrowBuy      = clrDodgerBlue; // BUY arrow color
input color  InpArrowSell     = clrRed;  // SELL arrow color

//--- globals -------------------------------------------------------
CTrade  trade;

int hATRFast   = INVALID_HANDLE;
int hATRSlow   = INVALID_HANDLE;
int hEMAFast   = INVALID_HANDLE;
int hEMASlow   = INVALID_HANDLE;
int hEMAFilter = INVALID_HANDLE;
int hStoch     = INVALID_HANDLE;
int hADX       = INVALID_HANDLE;
int hRSI       = INVALID_HANDLE;

datetime g_lastBarTime    = 0;
int      g_consecImpulses = 0;

int      g_pendingType   = 0;     // 1 = Buy Limit, -1 = Sell Limit, 0 = none
ulong    g_pendingTicket = 0;
double   g_pendingPrice  = 0.0;
int      g_pendingBars   = 0;

int      g_positionDir   = 0;     // 0 = flat, 1 = long, -1 = short
datetime g_lastTableTime = 0;
string   g_prefix        = "CYB_TBL_";
string   g_arrowPrefix   = "CYB_ARR_";

ulong    g_seenPos[];             // tickets already logged to Journal
datetime g_entryDay      = 0;
int      g_entriesToday  = 0;

//--- snapshot of one closed bar ------------------------------------
struct Snap
{
   double open, high, low, close;
   double atrFast, atrSlow, atrSlowMA, atrRatio;
   bool   atrChop, consolidation, chop;
   double candleRange, bodyRange;
   bool   bullImpulse, bearImpulse;
   int    consecImpulses;
   double wickDensity;
   bool   absorption;
   double vwap, fastEma, slowEma, filterEma;
   double stochK, stochD, stochKPrev, stochDPrev;
   double diPlus, diMinus, adx, rsi;
   int    trendDir;
   double spreadChange;
   bool   accelerating;
   double highestHigh3, lowestLow3;
   double intensity, prob;
   bool   stochBullCross, stochBearCross;
   bool   buyWickRej, sellWickRej, exhausted;
   bool   pivotHigh, pivotLow;
};
Snap g_snap;

//+------------------------------------------------------------------+
//| Init                                                             |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFillingBySymbol(_Symbol);

   hATRFast   = iATR(_Symbol, InpSignalTF, 3);
   hATRSlow   = iATR(_Symbol, InpSignalTF, 12);
   hEMAFast   = iMA(_Symbol, InpSignalTF, 5, 0, MODE_EMA, PRICE_CLOSE);
   hEMASlow   = iMA(_Symbol, InpSignalTF, 15, 0, MODE_EMA, PRICE_CLOSE);
   hEMAFilter = iMA(_Symbol, InpSignalTF, 50, 0, MODE_EMA, PRICE_CLOSE);
   hStoch     = iStochastic(_Symbol, InpSignalTF, InpStochK, InpStochD, InpStochSmooth, MODE_SMA, STO_LOWHIGH);
   hADX       = iADX(_Symbol, InpSignalTF, 10);
   hRSI       = iRSI(_Symbol, InpSignalTF, 5, PRICE_CLOSE);

   if(hATRFast == INVALID_HANDLE || hATRSlow == INVALID_HANDLE ||
      hEMAFast == INVALID_HANDLE || hEMASlow == INVALID_HANDLE ||
      hEMAFilter == INVALID_HANDLE || hStoch == INVALID_HANDLE ||
      hADX == INVALID_HANDLE || hRSI == INVALID_HANDLE)
   {
      Print("Nepodarilo se vytvorit handle indikatoru.");
      return INIT_FAILED;
   }

   if(_Period != InpSignalTF)
      Print("Info: signals always use ", EnumToString(InpSignalTF),
            ". Open a ", EnumToString(InpSignalTF), " chart for the same candle view.");

   FindPending();

   PrintFormat("FX Cyber M1 Scalper v3.21 start | %s %s | lot=%s | SL=%.1f ATR (InpTPatr) TP=%.1f ATR (InpSLatr) | signal=%s | arrows=%s",
               _Symbol, EnumToString(InpSignalTF), DoubleToString(InpLots, 2),
               InpTPatr, InpSLatr, EnumToString(InpSignalMode),
               (InpShowArrows ? "ON" : "OFF"));
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Deinit                                                           |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(hATRFast   != INVALID_HANDLE) IndicatorRelease(hATRFast);
   if(hATRSlow   != INVALID_HANDLE) IndicatorRelease(hATRSlow);
   if(hEMAFast   != INVALID_HANDLE) IndicatorRelease(hEMAFast);
   if(hEMASlow   != INVALID_HANDLE) IndicatorRelease(hEMASlow);
   if(hEMAFilter != INVALID_HANDLE) IndicatorRelease(hEMAFilter);
   if(hStoch     != INVALID_HANDLE) IndicatorRelease(hStoch);
   if(hADX       != INVALID_HANDLE) IndicatorRelease(hADX);
   if(hRSI       != INVALID_HANDLE) IndicatorRelease(hRSI);
   Comment("");
   RemoveTable();
   ObjectsDeleteAll(0, g_arrowPrefix);
}

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
bool GetBuf(const int handle, const int buffer, const int shift, double &value)
{
   double a[1];
   if(CopyBuffer(handle, buffer, shift, 1, a) < 1) return false;
   value = a[0];
   return true;
}

double Range10(const double &hi[], const double &lo[], const int shift)
{
   double hh = hi[shift];
   double ll = lo[shift];
   for(int i = shift; i < shift + 10; i++)
   {
      if(hi[i] > hh) hh = hi[i];
      if(lo[i] < ll) ll = lo[i];
   }
   return hh - ll;
}

// Session VWAP (reset every day), close * tick_volume / tick_volume
double SessionVWAP(bool &ok)
{
   ok = false;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int n = CopyRates(_Symbol, InpSignalTF, 0, 1000, r);
   if(n < 1) return 0.0;

   MqlDateTime dt;
   TimeToStruct(r[0].time, dt);
   dt.hour = 0;
   dt.min  = 0;
   dt.sec  = 0;
   datetime dayStart = StructToTime(dt);

   double pv = 0.0, vol = 0.0;
   for(int i = 0; i < n; i++)
   {
      if(r[i].time < dayStart) break;
      pv  += r[i].close * (double)r[i].tick_volume;
      vol += (double)r[i].tick_volume;
   }
   if(vol <= 0.0) return 0.0;
   ok = true;
   return pv / vol;
}

int GetPositionDir()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      long type = PositionGetInteger(POSITION_TYPE);
      return (type == POSITION_TYPE_BUY) ? 1 : -1;
   }
   return 0;
}

void CloseAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      trade.PositionClose(tk);
   }
}

// Limit / stop order checks: order price on the right side of the market
// and stop loss / take profit at least the stop level away.
bool EntryStopsOk(const int dir, const bool isStop, const double price, const double sl, const double tp)
{
   double pt = _Point;
   long stops = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double d   = stops * pt;
   if(dir == 1)
   {
      if(isStop) { if(price < ask + d) return false; }   // Buy Stop must be above the market
      else       { if(price > ask - d) return false; }   // Buy Limit must be below the market
      if(price - sl < d)  return false;
      if(tp - price < d)  return false;
   }
   else
   {
      if(isStop) { if(price > bid - d) return false; }   // Sell Stop must be below the market
      else       { if(price < bid + d) return false; }   // Sell Limit must be above the market
      if(sl - price < d)  return false;
      if(price - tp < d)  return false;
   }
   return true;
}

// Resume tracking of a pending order after EA restart / recompile
bool FindPending()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagic) continue;
      long type = OrderGetInteger(ORDER_TYPE);
      if(type == ORDER_TYPE_BUY_STOP || type == ORDER_TYPE_BUY_LIMIT)       g_pendingType = 1;
      else if(type == ORDER_TYPE_SELL_STOP || type == ORDER_TYPE_SELL_LIMIT) g_pendingType = -1;
      else continue;
      g_pendingTicket = tk;
      g_pendingPrice  = OrderGetDouble(ORDER_PRICE_OPEN);
      g_pendingBars   = 0;
      Print("Pending order found after restart | ticket=", IntegerToString((long)tk),
            " price=", DoubleToString(g_pendingPrice, _Digits));
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Calculate snapshot of the last closed bar                        |
//+------------------------------------------------------------------+
bool CalcSnap(Snap &s)
{
   double hi[], lo[], cl[], op[];
   ArraySetAsSeries(hi, true);
   ArraySetAsSeries(lo, true);
   ArraySetAsSeries(cl, true);
   ArraySetAsSeries(op, true);
   if(CopyHigh(_Symbol, InpSignalTF, 0, 80, hi)  < 60) return false;
   if(CopyLow(_Symbol, InpSignalTF, 0, 80, lo)   < 60) return false;
   if(CopyClose(_Symbol, InpSignalTF, 0, 80, cl) < 10) return false;
   if(CopyOpen(_Symbol, InpSignalTF, 0, 80, op)  < 10) return false;

   s.high  = hi[1];
   s.low   = lo[1];
   s.close = cl[1];
   s.open  = op[1];

   // ---- volatility ----
   if(!GetBuf(hATRFast, 0, 1, s.atrFast)) return false;
   if(!GetBuf(hATRSlow, 0, 1, s.atrSlow)) return false;
   if(s.atrSlow <= 0.0) return false;

   double atrArr[];
   if(CopyBuffer(hATRSlow, 0, 1, 100, atrArr) < 100) return false;
   double sum = 0.0;
   for(int i = 0; i < 100; i++) sum += atrArr[i];
   s.atrSlowMA = sum / 100.0;
   s.atrRatio  = s.atrFast / s.atrSlow;
   s.atrChop   = (s.atrRatio < InpChopThreshold) || (s.atrSlow < s.atrSlowMA * 0.4);

   double range10 = Range10(hi, lo, 1);
   double rsum = 0.0;
   for(int k = 1; k <= 50; k++) rsum += Range10(hi, lo, k);
   double range10MA = rsum / 50.0;
   s.consolidation  = (range10 < range10MA * 0.70);
   s.chop           = s.atrChop || s.consolidation;

   // ---- candle / impulse ----
   s.candleRange = s.high - s.low;
   s.bodyRange   = MathAbs(s.close - s.open);
   s.bullImpulse = (s.close > s.open) && (s.candleRange > InpImpulseMult * s.atrSlow) && !s.chop;
   s.bearImpulse = (s.close < s.open) && (s.candleRange > InpImpulseMult * s.atrSlow) && !s.chop;

   if(s.bullImpulse || s.bearImpulse) g_consecImpulses++;
   else                               g_consecImpulses = 0;
   s.consecImpulses = g_consecImpulses;

   double tw = 0.0, tr = 0.0;
   for(int k = 1; k <= 4; k++)
   {
      double twick = (hi[k] - MathMax(op[k], cl[k])) + (MathMin(op[k], cl[k]) - lo[k]);
      if(twick < 0.0) twick = 0.0;
      tw += twick;
      tr += (hi[k] - lo[k]);
   }
   s.wickDensity = (tr > 0.0) ? (tw / tr) * 100.0 : 0.0;
   s.absorption  = (s.wickDensity > 55.0) && !s.chop;

   // ---- trend ----
   if(!GetBuf(hEMAFast,   0, 1, s.fastEma))   return false;
   if(!GetBuf(hEMASlow,   0, 1, s.slowEma))   return false;
   if(!GetBuf(hEMAFilter, 0, 1, s.filterEma)) return false;
   s.trendDir = (s.fastEma > s.slowEma) ? 1 : -1;

   double f2 = 0.0, s2 = 0.0;
   GetBuf(hEMAFast, 0, 2, f2);
   GetBuf(hEMASlow, 0, 2, s2);
   s.spreadChange = (s.fastEma - s.slowEma) - (f2 - s2);
   s.accelerating = (s.trendDir == 1 && s.spreadChange > 0) || (s.trendDir == -1 && s.spreadChange < 0);

   bool vok = false;
   s.vwap = SessionVWAP(vok);
   if(!vok) s.vwap = s.close;

   // ---- oscillators ----
   if(!GetBuf(hStoch, 0, 1, s.stochK))    return false;
   if(!GetBuf(hStoch, 0, 2, s.stochKPrev)) return false;
   if(!GetBuf(hStoch, 1, 1, s.stochD))    return false;
   if(!GetBuf(hStoch, 1, 2, s.stochDPrev)) return false;
   if(!GetBuf(hADX, 1, 1, s.diPlus))      return false;
   if(!GetBuf(hADX, 2, 1, s.diMinus))     return false;
   if(!GetBuf(hADX, 0, 1, s.adx))         return false;
   if(!GetBuf(hRSI, 0, 1, s.rsi))         return false;

   s.stochBullCross = (s.stochK > s.stochD) && (s.stochKPrev <= s.stochDPrev);
   s.stochBearCross = (s.stochK < s.stochD) && (s.stochKPrev >= s.stochDPrev);

   s.highestHigh3 = MathMax(hi[1], MathMax(hi[2], hi[3]));
   s.lowestLow3   = MathMin(lo[1], MathMin(lo[2], lo[3]));

   // ---- PA wick rejection ----
   s.buyWickRej  = ((s.high - MathMax(s.open, s.close)) > s.bodyRange * 1.4) && (s.stochK > 78 || s.rsi > 68);
   s.sellWickRej = ((MathMin(s.open, s.close) - s.low) > s.bodyRange * 1.4) && (s.stochK < 22 || s.rsi < 32);

   // ---- intensity score 0..100 ----
   int points = 0;
   if(!s.chop)
   {
      if((s.fastEma > s.slowEma && s.close > s.vwap) || (s.fastEma < s.slowEma && s.close < s.vwap)) points += 30;
      if((s.close > s.filterEma && s.trendDir == 1) || (s.close < s.filterEma && s.trendDir == -1)) points += 20;
      bool diOk = (s.diPlus > s.diMinus && s.trendDir == 1) ||
                  (s.close < s.filterEma ? (s.diMinus > s.diPlus) : (s.diMinus > s.diPlus && s.trendDir == -1));
      if(diOk) points += 20;
      if(s.adx > InpAdxLevel) points += 15;
      if(s.accelerating)      points += 15;
      s.intensity = (double)points;
   }
   else
      s.intensity = 25.0;

   // ---- continuation probability ----
   if(!s.chop)
   {
      double base = 45.0 + s.adx;
      if(s.trendDir == 1 && s.rsi < 88)  base += 10.0;
      if(s.trendDir == -1 && s.rsi > 12) base += 10.0;
      s.prob = MathMax(30.0, MathMin(95.0, base));
   }
   else
      s.prob = 30.0;

   // ---- exhaustion ----
   s.exhausted = false;
   if(s.intensity > 70.0)
   {
      if((s.trendDir == 1  && (s.spreadChange < 0 || s.buyWickRej)) ||
         (s.trendDir == -1 && (s.spreadChange > 0 || s.sellWickRej)))
         s.exhausted = true;
   }

   // ---- pivots (left 2 / right 2), confirmed at shift 2 ----
   s.pivotHigh = (hi[2] > hi[0] && hi[2] > hi[1] && hi[2] > hi[3] && hi[2] > hi[4]);
   s.pivotLow  = (lo[2] < lo[0] && lo[2] < lo[1] && lo[2] < lo[3] && lo[2] < lo[4]);

   return true;
}

//+------------------------------------------------------------------+
//| Market entry (mode CYB_MARKET)                                   |
//| SL/TP di-swap: SL pakai InpTPatr (dekat), TP pakai InpSLatr      |
//+------------------------------------------------------------------+
void OpenMarket(const int dir, const Snap &s)
{
   double atr   = s.atrSlow;
   double price = (dir == 1) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double sl    = (dir == 1) ? price - InpTPatr * atr : price + InpTPatr * atr;  // swapped: SL = TP distance
   double tp    = (dir == 1) ? price + InpSLatr * atr : price - InpSLatr * atr;  // swapped: TP = SL distance
   sl = NormalizeDouble(sl, _Digits);
   tp = NormalizeDouble(tp, _Digits);
   bool ok = (dir == 1) ? trade.Buy(InpLots, _Symbol, 0.0, sl, tp, "CYBER BUY")
                        : trade.Sell(InpLots, _Symbol, 0.0, sl, tp, "CYBER SELL");
   if(ok)
      Print("MARKET ", (dir == 1 ? "BUY" : "SELL"), " opened | sl=", DoubleToString(sl, _Digits),
            " tp=", DoubleToString(tp, _Digits));
   else
      Print("Order send failed | retcode=", (int)trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| Place pending order: breakout stop or pullback limit             |
//| SL/TP di-swap: SL pakai InpTPatr (dekat), TP pakai InpSLatr      |
//+------------------------------------------------------------------+
void PlacePending(const int dir, const Snap &s)
{
   double atr    = s.atrSlow;
   bool   isStop = (InpEntryMode == CYB_BREAKOUT);
   double price;
   if(isStop)
   {
      if(dir == 1) price = s.highestHigh3 + InpBreakoutATR * atr;
      else         price = s.lowestLow3   - InpBreakoutATR * atr;
   }
   else
   {
      if(dir == 1) price = s.close - InpPullbackATR * atr;
      else         price = s.close + InpPullbackATR * atr;
   }
   price = NormalizeDouble(price, _Digits);
   double sl = NormalizeDouble((dir == 1) ? price - InpTPatr * atr : price + InpTPatr * atr, _Digits);  // swapped
   double tp = NormalizeDouble((dir == 1) ? price + InpSLatr * atr : price - InpSLatr * atr, _Digits);  // swapped

   if(!EntryStopsOk(dir, isStop, price, sl, tp))
   {
      Print("Pending skipped: price or stops too close | dir=", dir,
            " price=", DoubleToString(price, _Digits),
            " sl=", DoubleToString(sl, _Digits),
            " tp=", DoubleToString(tp, _Digits));
      if(InpFallbackMarket) OpenMarket(dir, s);
      return;
   }

   bool ok = false;
   if(isStop)
   {
      if(dir == 1) ok = trade.BuyStop(InpLots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, "CYBER BUY-STOP");
      else         ok = trade.SellStop(InpLots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, "CYBER SELL-STOP");
   }
   else
   {
      if(dir == 1) ok = trade.BuyLimit(InpLots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, "CYBER BUY-LIMIT");
      else         ok = trade.SellLimit(InpLots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, "CYBER SELL-LIMIT");
   }

   if(ok)
   {
      g_pendingType   = dir;
      g_pendingTicket = trade.ResultOrder();
      g_pendingPrice  = price;
      g_pendingBars   = 0;
      string kind = isStop ? (dir == 1 ? "BUY-STOP" : "SELL-STOP") : (dir == 1 ? "BUY-LIMIT" : "SELL-LIMIT");
      Print("PENDING ", kind, " placed | ticket=", IntegerToString((long)g_pendingTicket),
            " price=", DoubleToString(price, _Digits), " sl=", DoubleToString(sl, _Digits),
            " tp=", DoubleToString(tp, _Digits), " score=", DoubleToString(s.intensity, 0),
            " prob=", DoubleToString(s.prob, 0));
   }
   else
   {
      Print("Order send failed | retcode=", (int)trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
      if(InpFallbackMarket) OpenMarket(dir, s);
   }
}

//+------------------------------------------------------------------+
//| Signal calculation (strict = original HUD, auto = M1 scalping)   |
//+------------------------------------------------------------------+
void ComputeSetup(const Snap &s, bool &buy, bool &sell)
{
   bool strictBuy  = s.bullImpulse && s.trendDir == 1  && s.intensity >= 50.0 &&
                     s.prob >= InpProbTrigger && s.stochBullCross;
   bool strictSell = s.bearImpulse && s.trendDir == -1 && s.intensity >= 50.0 &&
                     s.prob >= InpProbTrigger && s.stochBearCross;

   if(InpSignalMode == CYB_SIGNAL_STRICT)
   {
      buy  = strictBuy;
      sell = strictSell;
      return;
   }

   // Auto scalp: trend direction + one momentum check on every closed M1 bar.
   // This gives many buy/sell entries like the chart in the screenshot.
   bool fastChop = (s.atrRatio < InpChopThreshold);
   buy  = (s.trendDir == 1)  && !fastChop &&
          (s.close > s.open || s.stochK > s.stochD || strictBuy);
   sell = (s.trendDir == -1) && !fastChop &&
          (s.close < s.open || s.stochK < s.stochD || strictSell);
   if(buy && sell) { buy = false; sell = false; }
}

//+------------------------------------------------------------------+
//| Signal arrow on the chart (same look as the indicator arrows)    |
//+------------------------------------------------------------------+
void DrawSignalArrow(const Snap &s, const int dir, const bool on)
{
   if(!InpShowArrows || !on) return;
   datetime bt = iTime(_Symbol, InpSignalTF, 1);
   if(bt <= 0) return;

   string name = g_arrowPrefix + (dir > 0 ? "B_" : "S_") + IntegerToString((long)bt);
   if(ObjectFind(0, name) >= 0) return;

   double atr   = (s.atrSlow > 0.0) ? s.atrSlow : 10.0 * _Point;
   double price = (dir > 0) ? s.low - 0.25 * atr : s.high + 0.25 * atr;
   if(!ObjectCreate(0, name, OBJ_ARROW, 0, bt, price)) return;

   ObjectSetInteger(0, name, OBJPROP_ARROWCODE, (dir > 0 ? 233 : 234));
   ObjectSetInteger(0, name, OBJPROP_COLOR, (dir > 0 ? InpArrowBuy : InpArrowSell));
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, (dir > 0 ? ANCHOR_TOP : ANCHOR_BOTTOM));
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
}

//+------------------------------------------------------------------+
//| New bar logic                                                    |
//+------------------------------------------------------------------+
void OnNewBar()
{
   Snap s;
   if(!CalcSnap(s)) return;
   g_snap = s;

   // ---------- 0) signal arrows: drawn on every bar where the setup fires ----------
   bool buySetup = false, sellSetup = false;
   ComputeSetup(s, buySetup, sellSetup);
   DrawSignalArrow(s, +1, buySetup);
   DrawSignalArrow(s, -1, sellSetup);

   int posDir = GetPositionDir();
   g_positionDir = posDir;

   // ---------- 1) manage open position (PA exits are optional; TP/SL are broker-side) ----------
   if(posDir != 0)
   {
      g_pendingType   = 0;
      g_pendingTicket = 0;

      // v2 default: no early PA exit, the trade runs to TP or SL.
      if(!InpUsePaExits) return;

      bool   exitNow = false;
      string why     = "";
      if(posDir == 1)
      {
         if(s.buyWickRej)                                        { exitNow = true; why = "PEAK REJECTION"; }
         else if(s.stochK < s.stochD && s.stochKPrev > 75)       { exitNow = true; why = "STOCH EXIT"; }
         else if(s.pivotHigh || s.exhausted || s.trendDir == -1) { exitNow = true; why = "EXHAUSTION/FLIP"; }
         else if(s.chop)                                         { exitNow = true; why = "CHOP FILTER"; }
      }
      else
      {
         if(s.sellWickRej)                                       { exitNow = true; why = "PEAK REJECTION"; }
         else if(s.stochK > s.stochD && s.stochKPrev < 25)       { exitNow = true; why = "STOCH EXIT"; }
         else if(s.pivotLow || s.exhausted || s.trendDir == 1)   { exitNow = true; why = "EXHAUSTION/FLIP"; }
         else if(s.chop)                                         { exitNow = true; why = "CHOP FILTER"; }
      }

      if(exitNow)
      {
         CloseAllPositions();
         Print("EXIT ", (posDir == 1 ? "BUY" : "SELL"), " | reason=", why);
         g_positionDir = 0;
      }
      return;
   }

   // ---------- 2) manage pending stop order ----------
   if(g_pendingType != 0)
   {
      if(!OrderSelect(g_pendingTicket))
      {
         // order was filled, deleted or expired by the broker
         g_pendingType   = 0;
         g_pendingTicket = 0;
         return;
      }

      g_pendingBars++;

      bool   cancelOrder = false;
      string why         = "";
      int tdir = InpFade ? -s.trendDir : s.trendDir;
      if(g_pendingBars >= InpMaxExpiration)      { cancelOrder = true; why = "TIMEOUT"; }
      else if(s.chop)                            { cancelOrder = true; why = "CHOP"; }
      else if(g_pendingType == 1  && tdir == -1) { cancelOrder = true; why = "FLIP"; }
      else if(g_pendingType == -1 && tdir == 1)  { cancelOrder = true; why = "FLIP"; }

      if(cancelOrder)
      {
         if(trade.OrderDelete(g_pendingTicket))
            Print("PENDING order canceled | reason=", why);
         g_pendingType   = 0;
         g_pendingTicket = 0;
      }
      return;
   }

   // ---------- 3) look for a new setup ----------
   if(g_pendingType == 0)
   {
      FindPending();
      if(g_pendingType != 0) return;
   }

   int dirn = 0;
   if(buySetup && !sellSetup)       dirn = 1;
   else if(sellSetup && !buySetup)  dirn = -1;
   if(dirn == 0) return;

   if(InpFade) dirn = -dirn;
   if(InpEntryMode == CYB_MARKET) OpenMarket(dirn, s);
   else                           PlacePending(dirn, s);
}

//+------------------------------------------------------------------+
//| Stats from deal history (magic + symbol filtered)                 |
//+------------------------------------------------------------------+
void CalcStats(const datetime from, const datetime to, int &trades, int &wins, double &net)
{
   trades = 0; wins = 0; net = 0.0;
   if(!HistorySelect(from, to)) return;
   int total = HistoryDealsTotal();
   long curPos = 0;
   double cur = 0.0;
   bool have = false;
   for(int i = 0; i < total; i++)
   {
      ulong tk = HistoryDealGetTicket(i);
      if(tk == 0) continue;
      if(HistoryDealGetString(tk, DEAL_SYMBOL) != _Symbol) continue;
      if((ulong)HistoryDealGetInteger(tk, DEAL_MAGIC) != InpMagic) continue;
      long entry = HistoryDealGetInteger(tk, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY) continue;
      long posId = HistoryDealGetInteger(tk, DEAL_POSITION_ID);
      double p = HistoryDealGetDouble(tk, DEAL_PROFIT) + HistoryDealGetDouble(tk, DEAL_SWAP) +
                 HistoryDealGetDouble(tk, DEAL_COMMISSION) + HistoryDealGetDouble(tk, DEAL_FEE);
      if(have && posId != curPos)
      {
         trades++; if(cur > 0.0) wins++; net += cur;
         cur = 0.0;
      }
      curPos = posId; cur += p; have = true;
   }
   if(have) { trades++; if(cur > 0.0) wins++; net += cur; }
}

datetime DayStart(const datetime t)
{
   MqlDateTime dt; TimeToStruct(t, dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   return StructToTime(dt);
}

datetime MonthStart(const datetime t)
{
   MqlDateTime dt; TimeToStruct(t, dt);
   dt.day = 1; dt.hour = 0; dt.min = 0; dt.sec = 0;
   return StructToTime(dt);
}

//+------------------------------------------------------------------+
//| Journal log: every new opened position (entry, SL, TP, day count) |
//+------------------------------------------------------------------+
void LogNewEntries()
{
   datetime now = TimeCurrent();
   if(DayStart(now) != g_entryDay)
   {
      g_entryDay     = DayStart(now);
      g_entriesToday = 0;
   }

   // remove tickets that are no longer open
   for(int i = ArraySize(g_seenPos) - 1; i >= 0; i--)
   {
      if(!PositionSelectByTicket(g_seenPos[i]))
      {
         int n = ArraySize(g_seenPos);
         for(int k = i; k < n - 1; k++) g_seenPos[k] = g_seenPos[k + 1];
         ArrayResize(g_seenPos, n - 1);
      }
   }

   // log every position of this EA that is not logged yet
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      bool seen = false;
      for(int k = 0; k < ArraySize(g_seenPos); k++)
         if(g_seenPos[k] == tk) { seen = true; break; }
      if(seen) continue;

      int n = ArraySize(g_seenPos);
      ArrayResize(g_seenPos, n + 1);
      g_seenPos[n] = tk;

      g_entriesToday++;
      long   ptype = PositionGetInteger(POSITION_TYPE);
      double px    = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double vol   = PositionGetDouble(POSITION_VOLUME);

      PrintFormat("ENTRY #%d today | %s %s %s @ %s | SL %s | TP %s | ticket=%s",
                  g_entriesToday, _Symbol,
                  (ptype == POSITION_TYPE_BUY ? "BUY" : "SELL"),
                  DoubleToString(vol, 2), DoubleToString(px, _Digits),
                  (sl > 0.0 ? DoubleToString(sl, _Digits) : "-"),
                  (tp > 0.0 ? DoubleToString(tp, _Digits) : "-"),
                  IntegerToString((long)tk));
   }
}

double FloatingPL()
{
   double pl = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      pl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return pl;
}

//+------------------------------------------------------------------+
//| On-chart table                                                   |
//+------------------------------------------------------------------+
void SetRow(const int row, const string text, color clr)
{
   string name = g_prefix + "R" + IntegerToString(row);
   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, InpTableX + 8);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, InpTableY + 8 + row * 16);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   }
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
}

string WRText(const int trades, const int wins)
{
   if(trades <= 0) return "-";
   return DoubleToString(100.0 * wins / trades, 1) + "%";
}

void DrawTable()
{
   if(!InpShowTable) return;
   string bg = g_prefix + "BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, InpTableX);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, InpTableY);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 360);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 200);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'12,16,32');
      ObjectSetInteger(0, bg, OBJPROP_COLOR, clrDimGray);
      ObjectSetInteger(0, bg, OBJPROP_BACK, false);
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }

   datetime now = TimeCurrent();
   int nD, wD, nM, wM, nT, wT;
   double pD, pM, pT;
   CalcStats(DayStart(now),   now, nD, wD, pD);
   CalcStats(MonthStart(now), now, nM, wM, pM);
   CalcStats(D'2000.01.01',   now, nT, wT, pT);

   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   double fl  = FloatingPL();

   string status = "FLAT";
   if(g_positionDir == 1)       status = "LONG";
   else if(g_positionDir == -1) status = "SHORT";
   else if(g_pendingType == 1)  status = "BUY PENDING @ " + DoubleToString(g_pendingPrice, _Digits);
   else if(g_pendingType == -1) status = "SELL PENDING @ " + DoubleToString(g_pendingPrice, _Digits);

   int spread = (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   color cPos = clrLime;
   color cNeg = clrTomato;
   color cTxt = clrWhite;

   SetRow(0,  "FX CYBER M1 SCALPER v3.21  " + _Symbol + " " + EnumToString(InpSignalTF), clrDeepSkyBlue);
   SetRow(1,  StringFormat("%-11s %s %.2f", "Balance", cur, bal), cTxt);
   SetRow(2,  StringFormat("%-11s %s %.2f  Float %.2f", "Equity", cur, eq, fl), fl >= 0 ? cTxt : cNeg);
   SetRow(3,  "--------------------------------------------", clrDimGray);
   SetRow(4,  StringFormat("%-11s %.2f  %d trades  WR %s", "Today", pD, nD, WRText(nD, wD)), pD >= 0 ? cPos : cNeg);
   SetRow(5,  StringFormat("%-11s %.2f  %d trades  WR %s", "This month", pM, nM, WRText(nM, wM)), pM >= 0 ? cPos : cNeg);
   SetRow(6,  StringFormat("%-11s %.2f  %d trades  WR %s", "All time", pT, nT, WRText(nT, wT)), pT >= 0 ? cPos : cNeg);
   SetRow(7,  "--------------------------------------------", clrDimGray);
   SetRow(8,  StringFormat("%-11s %d win / %d loss", "Result", wT, nT - wT), cTxt);
   SetRow(9,  StringFormat("%-11s %s", "Status", status), clrGold);
   SetRow(10, StringFormat("%-11s %d pts    ATR %.5f", "Spread", spread, g_snap.atrSlow), cTxt);
}

void RemoveTable()
{
   ObjectsDeleteAll(0, g_prefix);
}

//+------------------------------------------------------------------+
//| Chart comment                                                    |
//+------------------------------------------------------------------+
void UpdateComment()
{
   string status = "FLAT";
   if(g_positionDir == 1)        status = "LONG";
   else if(g_positionDir == -1)  status = "SHORT";
   else if(g_pendingType == 1)   status = "PENDING BUY @ " + DoubleToString(g_pendingPrice, _Digits);
   else if(g_pendingType == -1)  status = "PENDING SELL @ " + DoubleToString(g_pendingPrice, _Digits);

   string txt = "FX Cyber HUD Matrix v13 - AutoTrader\n";
   txt += "State: " + status + "\n";
   txt += "Trend: " + (g_snap.trendDir == 1 ? "UP" : "DOWN") + "   Chop: " + (g_snap.chop ? "YES" : "no") + "\n";
   txt += "Score: " + DoubleToString(g_snap.intensity, 0) + " / 100   Prob: " + DoubleToString(g_snap.prob, 0) + " %\n";
   txt += "ATR slow: " + DoubleToString(g_snap.atrSlow, _Digits) + "\n";
   Comment(txt);
}

//+------------------------------------------------------------------+
//| Tick                                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) return;

   datetime t = iTime(_Symbol, InpSignalTF, 0);
   if(t > 0 && t != g_lastBarTime)
   {
      g_lastBarTime = t;
      OnNewBar();
   }
   if(InpShowComment) UpdateComment();
   LogNewEntries();

   datetime now = TimeCurrent();
   if(InpShowTable && now != g_lastTableTime)
   {
      g_lastTableTime = now;
      DrawTable();
   }
}
//+------------------------------------------------------------------+
