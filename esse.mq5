//+------------------------------------------------------------------+
//|                                            SMC_Scalper_Cent.mq5  |
//|            SMC + EMA Flow Scalper untuk XAUUSDc / akun cent     |
//|            Timeframe sinyal : M1 (evaluasi tiap tick)           |
//|            Default TP 1.00 / SL 2.00 harga XAU (mode harga)     |
//+------------------------------------------------------------------+
#property copyright "Freecode"
#property version   "2.02"
#property description "SMC + EMA Flow Scalper untuk akun cent / XAUUSDc."
#property description "Mode flow: EMA 9/21/50 + bias struktur SMC (BOS/CHoCH),"
#property description "sinyal dicek tiap tick, maksimal 1 entry per bar M1."
#property description "Mode retest: BOS/CHoCH + Order Block/FVG + retest (selektif)."
#property description "v2.01: input lot diganti nama ke InpLotSize (default 0.01) agar nilai lama 0.05 tidak terbawa."
#property description "v2.02: TP/SL dihitung dari harga trigger (BUY=Bid, SELL=Ask) supaya tidak keseret spread HFM Cent."

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| Enum mode                                                        |
//+------------------------------------------------------------------+
enum ENUM_SIGNAL_MODE
{
   MODE_SMC_EMA_FLOW   = 0,   // SMC + EMA flow (frekuensi tinggi)
   MODE_SMC_POI_RETEST = 1    // SMC POI retest (selektif)
};

enum ENUM_DIST_UNIT
{
   DIST_PRICE = 0,            // Harga (XAU: 1.00 = 1.00 dolar/ounce)
   DIST_PIPS  = 1             // Pips
};

//+------------------------------------------------------------------+
//| Input EA                                                         |
//+------------------------------------------------------------------+
input group "=== 1. Identitas & Lot ==="
input long   InpMagic                  = 20261229;   // Magic number (unik per chart)
input string InpComment                = "SMC Scalp"; // Komentar order (maks 31 karakter)
input double InpLotSize                = 0.01;       // Lot tetap (default 0.01; 0 = auto lot dari risiko)
input double InpRiskPercent            = 1.0;        // Risiko per trade (% balance) untuk auto lot
input bool   InpAllowMinLotFallback    = true;       // Auto lot < min -> pakai lot min (risiko bisa > risk%)
input double InpMaxMarginPercent       = 30.0;       // Batas margin terpakai (% free margin)
input int    InpDeviationPoints        = 20;         // Deviation / slippage (points)

input group "=== 2. Take Profit & Stop Loss ==="
input ENUM_DIST_UNIT InpDistanceUnit   = DIST_PRICE; // Satuan TP/SL (harga XAU atau pips)
input double InpTPValue                = 1.00;       // Take Profit (harga XAU atau pips)
input double InpSLValue                = 2.00;       // Stop Loss (harga XAU atau pips)
input double InpPipSizeOverride        = 0.0;        // 1 pip manual untuk mode PIPS (0=auto)

input group "=== 3. Mode Sinyal & EMA ==="
input ENUM_SIGNAL_MODE InpSignalMode   = MODE_SMC_EMA_FLOW; // Mode sinyal
input int    InpEMAFast                = 9;          // EMA cepat (M1, close)
input int    InpEMASlow                = 21;         // EMA sedang (M1, close)
input int    InpEMATrend               = 50;         // EMA tren (M1, close)
input bool   InpRequireSMCBias         = true;       // WAJIB searah struktur SMC terakhir (BOS/CHoCH)
input bool   InpOneEntryPerBar         = true;       // Maksimal 1 entry per bar M1 (false = bisa re-entry)
input bool   InpCloseOnOpposite        = true;       // Tutup posisi bila arah EMA+SMC berbalik

input group "=== 4. Logika SMC (mode retest & bias) ==="
input int    InpSwingStrength          = 3;          // Kekuatan swing high/low (bar kiri & kanan)
input int    InpStructureLookback      = 80;         // Lookback struktur pasar (bar)
input int    InpOBLookback             = 12;         // Lookback Order Block (bar)
input int    InpFVGLookback            = 15;         // Lookback Fair Value Gap (bar)
input bool   InpUseOrderBlock          = true;       // Gunakan Order Block (OB) sebagai POI
input bool   InpUseFVG                 = true;       // Gunakan Fair Value Gap (FVG) sebagai POI
input bool   InpRequireLiquiditySweep  = false;      // Mode retest: wajib ada liquidity sweep sebelum break
input int    InpSweepLookback          = 12;         // Lookback deteksi liquidity sweep (bar)
input int    InpSweepPivotBars         = 5;          // Jumlah bar pivot yang disapu (sweep)
input int    InpSetupExpiryBars        = 20;         // Mode retest: masa berlaku setup (bar M1)
input double InpZoneTouchBufferPips    = 0.2;        // Toleransi sentuhan zona (pips)
input double InpInvalidationBufferPips = 0.5;        // Buffer invalidasi struktur (pips)

input group "=== 5. Filter & Proteksi ==="
input int    InpMaxTradesPerDay        = 50;         // Maksimum entry per hari (waktu server)
input int    InpCooldownBarsAfterLoss  = 1;          // Cooldown setelah loss (bar M1, 0 = off)
input double InpMaxSpreadValue         = 0.60;       // Spread maksimum (harga XAU; HFM Cent min ~0.32, 0.60 beri ruang saat spread melebar)
input bool   InpUseSessionFilter       = false;      // Aktifkan filter sesi (jam server)
input int    InpSessionStartHour       = 7;          // Jam mulai sesi (0-23, server)
input int    InpSessionEndHour         = 21;         // Jam selesai sesi (0-23; start=end berarti 24 jam)
input bool   InpTradeMonday            = true;       // Trading hari Senin
input bool   InpTradeTuesday           = true;       // Trading hari Selasa
input bool   InpTradeWednesday         = true;       // Trading hari Rabu
input bool   InpTradeThursday          = true;       // Trading hari Kamis
input bool   InpTradeFriday            = true;       // Trading hari Jumat

input group "=== 6. Tampilan ==="
input bool   InpShowPanel              = true;       // Tampilkan panel info di chart

//+------------------------------------------------------------------+
//| Struct setup SMC                                                 |
//+------------------------------------------------------------------+
struct SMCSetup
{
   bool     active;
   int      dir;            // +1 = BUY, -1 = SELL
   string   kind;           // "BOS" atau "CHoCH"
   bool     obValid;
   double   obTop;
   double   obBottom;
   bool     fvgValid;
   double   fvgTop;
   double   fvgBottom;
   double   invalidation;   // close di balik level ini = setup batal
   int      barsLeft;       // sisa umur setup dalam bar M1
   bool     sweep;          // ada liquidity sweep di kaki gerakan
};

//+------------------------------------------------------------------+
//| Global                                                           |
//+------------------------------------------------------------------+
CTrade      trade;
SMCSetup    g_buySetup;
SMCSetup    g_sellSetup;
MqlRates    g_rates[];

double      g_point            = 0.0;
double      g_pip              = 0.0;
int         g_digits           = 0;
int         g_lotDigits        = 2;
double      g_minLot           = 0.01;
double      g_maxLot           = 100.0;
double      g_lotStep          = 0.01;
double      g_minStopDist      = 0.0;
double      g_lastEffSLDist    = 0.0;
double      g_lastEffTPDist    = 0.0;

datetime    g_lastBarTime      = 0;
datetime    g_dayStart         = 0;
datetime    g_cooldownUntil    = 0;
datetime    g_lastEntryBar     = 0;
datetime    g_lastFailedEntryBar = 0;
int         g_tradesToday      = 0;
int         g_trend            = 0;     // +1 bullish, -1 bearish, 0 belum tahu
bool        g_hadPosition      = false;
ulong       g_trackedPositionId = 0;
string      g_lastNote         = "Menunggu sinyal SMC...";

// EMA M1 (nilai dari bar yang sudah close)
int         g_hEMAFast         = INVALID_HANDLE;
int         g_hEMASlow         = INVALID_HANDLE;
int         g_hEMATrend        = INVALID_HANDLE;
double      g_emaF0            = 0.0;   // EMA fast, bar closed terakhir
double      g_emaF1            = 0.0;   // EMA fast, satu bar sebelumnya
double      g_emaS0            = 0.0;   // EMA slow, bar closed terakhir
double      g_emaS1            = 0.0;   // EMA slow, satu bar sebelumnya
double      g_emaT0            = 0.0;   // EMA trend, bar closed terakhir
int         g_flowDir          = 0;     // arah flow EMA+SMC: +1 buy, -1 sell, 0 tunggu
bool        g_emaReady         = false;

void UpdatePanel();

//+------------------------------------------------------------------+
//| Helper umum                                                      |
//+------------------------------------------------------------------+
int VolumeDigits(const double step)
{
   int d = 0;
   double s = step;
   while(s < 1.0 - 1e-12 && d < 8)
   {
      s *= 10.0;
      d++;
   }
   return d;
}

double FloorLot(double lot)
{
   if(g_lotStep <= 0.0)
      return lot;
   lot = MathFloor(lot / g_lotStep + 1e-9) * g_lotStep;
   return NormalizeDouble(lot, g_lotDigits);
}

string DirLabel(const int dir)
{
   return (dir > 0 ? "BUY" : "SELL");
}

// Konversi nilai input TP/SL ke jarak harga.
double TPInputDistance()
{
   return (InpDistanceUnit == DIST_PRICE ? InpTPValue : InpTPValue * g_pip);
}

double SLInputDistance()
{
   return (InpDistanceUnit == DIST_PRICE ? InpSLValue : InpSLValue * g_pip);
}

// Ubah jarak harga menjadi teks sesuai satuan input.
string DistanceText(const double priceDist)
{
   if(InpDistanceUnit == DIST_PRICE)
      return DoubleToString(priceDist, g_digits) + " harga";
   return DoubleToString(g_pip > 0.0 ? priceDist / g_pip : 0.0, 1) + " pips";
}

// Nilai spread dalam satuan yang dipilih (harga XAU atau pips).
double SpreadInUnit(const double priceSpread)
{
   if(InpDistanceUnit == DIST_PRICE)
      return priceSpread;
   return (g_pip > 0.0 ? priceSpread / g_pip : 0.0);
}

string UnitLabel()
{
   return (InpDistanceUnit == DIST_PRICE ? "harga" : "pips");
}

// Teks untuk nilai yang sudah dalam satuan input (misal spread).
string UnitValueText(const double value)
{
   if(InpDistanceUnit == DIST_PRICE)
      return DoubleToString(value, g_digits) + " harga";
   return DoubleToString(value, 1) + " pips";
}

void ResetSetup(SMCSetup &s)
{
   s.active       = false;
   s.dir          = 0;
   s.kind         = "";
   s.obValid      = false;
   s.obTop        = 0.0;
   s.obBottom     = 0.0;
   s.fvgValid     = false;
   s.fvgTop       = 0.0;
   s.fvgBottom    = 0.0;
   s.invalidation = 0.0;
   s.barsLeft     = 0;
   s.sweep        = false;
}

string PoiLabel(const SMCSetup &s)
{
   string poi = "";
   if(s.obValid)
      poi = "OB";
   if(s.fvgValid)
      poi += (poi == "" ? "FVG" : "+FVG");
   if(poi == "")
      poi = "-";
   return poi;
}

string SetupZoneText(const SMCSetup &s)
{
   double lo = DBL_MAX;
   double hi = -DBL_MAX;
   if(s.obValid)
   {
      lo = MathMin(lo, s.obBottom);
      hi = MathMax(hi, s.obTop);
   }
   if(s.fvgValid)
   {
      lo = MathMin(lo, s.fvgBottom);
      hi = MathMax(hi, s.fvgTop);
   }
   if(lo == DBL_MAX || hi == -DBL_MAX)
      return "-";
   return DoubleToString(lo, g_digits) + " - " + DoubleToString(hi, g_digits);
}

//+------------------------------------------------------------------+
//| Posisi & riwayat                                                 |
//+------------------------------------------------------------------+
bool FindOpenPosition(ulong &ticket, int &dir)
{
   ticket = 0;
   dir    = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      ticket = t;
      dir    = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1);
      return true;
   }
   return false;
}

int CountOpenPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      count++;
   }
   return count;
}

datetime StartOfDay(const datetime t)
{
   MqlDateTime dt;
   TimeToStruct(t, dt);
   dt.hour = 0;
   dt.min  = 0;
   dt.sec  = 0;
   return StructToTime(dt);
}

int CountEntriesToday(const datetime dayStart)
{
   int count = 0;
   if(!HistorySelect(dayStart, TimeCurrent() + 60))
      return 0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != _Symbol)
         continue;
      if((long)HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagic)
         continue;
      if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY) == DEAL_ENTRY_IN)
         count++;
   }
   return count;
}

void UpdateTradesToday()
{
   datetime ds = StartOfDay(TimeCurrent());
   if(ds != g_dayStart)
   {
      g_dayStart    = ds;
      g_tradesToday = CountEntriesToday(ds);
   }
}

//+------------------------------------------------------------------+
//| Filter sesi, hari, spread, cooldown                              |
//+------------------------------------------------------------------+
bool IsSessionAllowed()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);

   if(dt.day_of_week == 0 || dt.day_of_week == 6)
      return false;
   if(dt.day_of_week == 1 && !InpTradeMonday)
      return false;
   if(dt.day_of_week == 2 && !InpTradeTuesday)
      return false;
   if(dt.day_of_week == 3 && !InpTradeWednesday)
      return false;
   if(dt.day_of_week == 4 && !InpTradeThursday)
      return false;
   if(dt.day_of_week == 5 && !InpTradeFriday)
      return false;

   if(!InpUseSessionFilter)
      return true;
   if(InpSessionStartHour == InpSessionEndHour)
      return true;

   int h = dt.hour;
   if(InpSessionStartHour < InpSessionEndHour)
      return (h >= InpSessionStartHour && h < InpSessionEndHour);
   return (h >= InpSessionStartHour || h < InpSessionEndHour);
}

bool IsSpreadOk(double &spreadValue)
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   spreadValue = SpreadInUnit(ask - bid);
   return (ask > 0.0 && bid > 0.0 && spreadValue <= InpMaxSpreadValue + 1e-9);
}

//+------------------------------------------------------------------+
//| Lacak posisi yang baru ditutup untuk cooldown setelah loss       |
//+------------------------------------------------------------------+
void TrackOpenPosition()
{
   ulong ticket = 0;
   int   dir    = 0;
   bool  isOpen = FindOpenPosition(ticket, dir);

   if(isOpen)
   {
      if(!g_hadPosition)
      {
         g_hadPosition       = true;
         g_trackedPositionId = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      }
      return;
   }

   if(!g_hadPosition)
      return;

   g_hadPosition = false;

   double net = 0.0;
   if(g_trackedPositionId != 0 && HistorySelectByPosition((long)g_trackedPositionId))
   {
      int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++)
      {
         ulong deal = HistoryDealGetTicket(i);
         if(deal == 0)
            continue;
         ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY);
         if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY || entry == DEAL_ENTRY_INOUT)
            net += HistoryDealGetDouble(deal, DEAL_PROFIT)
                 + HistoryDealGetDouble(deal, DEAL_SWAP)
                 + HistoryDealGetDouble(deal, DEAL_COMMISSION);
      }
   }

   PrintFormat("Posisi #%s ditutup. Net P/L = %.2f %s",
               IntegerToString((long)g_trackedPositionId), net, AccountInfoString(ACCOUNT_CURRENCY));
   g_lastNote = StringFormat("Posisi ditutup. Net P/L %.2f %s", net, AccountInfoString(ACCOUNT_CURRENCY));

   if(net < 0.0 && InpCooldownBarsAfterLoss > 0)
   {
      g_cooldownUntil = (datetime)((long)TimeCurrent() + (long)InpCooldownBarsAfterLoss * 60);
      PrintFormat("Cooldown aktif sampai %s (waktu server).",
                  TimeToString(g_cooldownUntil, TIME_DATE | TIME_MINUTES));
   }
   g_trackedPositionId = 0;
}

//+------------------------------------------------------------------+
//| Data bar M1 tertutup (index 0 = bar tertutup terbaru)            |
//+------------------------------------------------------------------+
int CopyClosedRates(MqlRates &rates[], const int count)
{
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(_Symbol, PERIOD_M1, 1, count, rates);
   if(copied > 0)
      ArrayResize(rates, copied);
   return copied;
}

//+------------------------------------------------------------------+
//| Swing high / low (fractal)                                       |
//+------------------------------------------------------------------+
bool IsSwingHigh(const MqlRates &r[], const int idx, const int strength)
{
   int n = ArraySize(r);
   if(idx - strength < 0 || idx + strength >= n)
      return false;
   for(int k = 1; k <= strength; k++)
   {
      if(r[idx].high < r[idx - k].high)
         return false;
      if(r[idx].high <= r[idx + k].high)
         return false;
   }
   return true;
}

bool IsSwingLow(const MqlRates &r[], const int idx, const int strength)
{
   int n = ArraySize(r);
   if(idx - strength < 0 || idx + strength >= n)
      return false;
   for(int k = 1; k <= strength; k++)
   {
      if(r[idx].low > r[idx - k].low)
         return false;
      if(r[idx].low >= r[idx + k].low)
         return false;
   }
   return true;
}

bool FindRecentSwingHigh(const MqlRates &r[], const int strength, const int maxIdx,
                         double &price, int &idx)
{
   int n    = ArraySize(r);
   int last = MathMin(maxIdx, n - strength - 1);
   for(int i = strength; i <= last; i++)
   {
      if(IsSwingHigh(r, i, strength))
      {
         price = r[i].high;
         idx   = i;
         return true;
      }
   }
   return false;
}

bool FindRecentSwingLow(const MqlRates &r[], const int strength, const int maxIdx,
                        double &price, int &idx)
{
   int n    = ArraySize(r);
   int last = MathMin(maxIdx, n - strength - 1);
   for(int i = strength; i <= last; i++)
   {
      if(IsSwingLow(r, i, strength))
      {
         price = r[i].low;
         idx   = i;
         return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Liquidity sweep: wick menembus pivot lalu close kembali          |
//+------------------------------------------------------------------+
bool HasBullishSweep(const MqlRates &r[], const int lookback, const int pivot)
{
   int n = ArraySize(r);
   for(int i = 0; i <= lookback && i + pivot < n; i++)
   {
      double priorLow = DBL_MAX;
      for(int k = 1; k <= pivot; k++)
         priorLow = MathMin(priorLow, r[i + k].low);
      if(r[i].low < priorLow - g_point * 0.5 && r[i].close > priorLow)
         return true;
   }
   return false;
}

bool HasBearishSweep(const MqlRates &r[], const int lookback, const int pivot)
{
   int n = ArraySize(r);
   for(int i = 0; i <= lookback && i + pivot < n; i++)
   {
      double priorHigh = -DBL_MAX;
      for(int k = 1; k <= pivot; k++)
         priorHigh = MathMax(priorHigh, r[i + k].high);
      if(r[i].high > priorHigh + g_point * 0.5 && r[i].close < priorHigh)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Order Block: candle berlawanan terakhir sebelum break            |
//+------------------------------------------------------------------+
bool FindBullishOB(const MqlRates &r[], const int lookback, double &top, double &bottom)
{
   int n     = ArraySize(r);
   int limit = MathMin(lookback, n - 2);
   for(int i = 1; i <= limit; i++)
   {
      if(r[i].close < r[i].open)
      {
         top    = r[i].high;
         bottom = r[i].low;
         return true;
      }
   }
   return false;
}

bool FindBearishOB(const MqlRates &r[], const int lookback, double &top, double &bottom)
{
   int n     = ArraySize(r);
   int limit = MathMin(lookback, n - 2);
   for(int i = 1; i <= limit; i++)
   {
      if(r[i].close > r[i].open)
      {
         top    = r[i].high;
         bottom = r[i].low;
         return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Fair Value Gap (3 candle imbalance)                              |
//+------------------------------------------------------------------+
bool FindBullishFVG(const MqlRates &r[], const int lookback, double &top, double &bottom)
{
   int n     = ArraySize(r);
   int limit = MathMin(lookback, n - 3);
   for(int i = 0; i <= limit; i++)
   {
      // candle terbaru i, candle tertua i+2
      if(r[i].low > r[i + 2].high)
      {
         bottom = r[i + 2].high;
         top    = r[i].low;
         return true;
      }
   }
   return false;
}

bool FindBearishFVG(const MqlRates &r[], const int lookback, double &top, double &bottom)
{
   int n     = ArraySize(r);
   int limit = MathMin(lookback, n - 3);
   for(int i = 0; i <= limit; i++)
   {
      if(r[i].high < r[i + 2].low)
      {
         bottom = r[i].high;
         top    = r[i + 2].low;
         return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Hitung lot: auto risk (account currency) / lot tetap + cek margin|
//+------------------------------------------------------------------+
double CalcLot(const int dir, const double entryPrice, const double slDistance,
               double &riskMoney, string &err)
{
   riskMoney = 0.0;
   err       = "";

   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0 || tickValue <= 0.0)
   {
      err = "Tick size/value simbol tidak valid";
      return 0.0;
   }

   double lossPerLot = slDistance / tickSize * tickValue;
   if(lossPerLot <= 0.0)
   {
      err = "Loss per lot tidak valid";
      return 0.0;
   }

   double lot = 0.0;
   if(InpLotSize > 0.0)
   {
      lot = InpLotSize;
   }
   else
   {
      double riskBudget = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
      if(riskBudget <= 0.0)
      {
         err = "Balance/risk budget tidak cukup";
         return 0.0;
      }
      lot = riskBudget / lossPerLot;
   }

   lot = FloorLot(lot);
   if(lot > g_maxLot)
      lot = FloorLot(g_maxLot);
   if(lot < g_minLot - 1e-9)
   {
      if(InpAllowMinLotFallback && InpLotSize <= 0.0)
      {
         // Risiko aktual bisa melebihi InpRiskPercent; akan dicatat saat entry.
         lot = g_minLot;
      }
      else
      {
         err = StringFormat("Lot hasil hitungan (%.4f) di bawah lot minimum %.2f",
                            lot, g_minLot);
         return 0.0;
      }
   }

   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   double marginCap  = freeMargin * InpMaxMarginPercent / 100.0;
   if(freeMargin <= 0.0 || marginCap <= 0.0)
   {
      err = "Free margin tidak cukup";
      return 0.0;
   }

   double margin = 0.0;
   int guard = 0;
   while(lot >= g_minLot - 1e-9 && guard < 2000)
   {
      if(!OrderCalcMargin((dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL),
                          _Symbol, lot, entryPrice, margin))
      {
         err = StringFormat("OrderCalcMargin gagal (error %d)", GetLastError());
         return 0.0;
      }
      if(margin <= marginCap)
         break;
      lot = FloorLot(lot - g_lotStep);
      guard++;
   }

   if(lot < g_minLot - 1e-9)
   {
      err = StringFormat("Margin cap %.0f%% free margin tidak cukup untuk lot minimum",
                         InpMaxMarginPercent);
      return 0.0;
   }

   riskMoney = lot * lossPerLot;
   return NormalizeDouble(lot, g_lotDigits);
}

//+------------------------------------------------------------------+
//| Buka posisi market dengan SL/TP tetap                            |
//+------------------------------------------------------------------+
bool OpenTrade(const int dir, const string reason)
{
   if(dir != 1 && dir != -1)
      return false;

   if(CountOpenPositions() > 0)
   {
      g_lastNote = "Masih ada posisi terbuka; entry baru dilewati.";
      return false;
   }
   if(g_tradesToday >= InpMaxTradesPerDay)
   {
      g_lastNote = StringFormat("Batas entry harian tercapai (%d).", InpMaxTradesPerDay);
      return false;
   }
   if(TimeCurrent() < g_cooldownUntil)
   {
      g_lastNote = StringFormat("Cooldown setelah loss sampai %s.",
                                TimeToString(g_cooldownUntil, TIME_MINUTES));
      return false;
   }
   if(!IsSessionAllowed())
   {
      g_lastNote = "Di luar sesi/hari trading yang diizinkan.";
      return false;
   }

   double spreadValue = 0.0;
   if(!IsSpreadOk(spreadValue))
   {
      g_lastNote = StringFormat("Entry dilewati: spread %s > maks %s.",
                                UnitValueText(spreadValue), UnitValueText(InpMaxSpreadValue));
      return false;
   }

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0)
   {
      g_lastNote = "Harga Ask/Bid tidak tersedia.";
      return false;
   }

   double entry  = (dir > 0 ? ask : bid);
   double spread = MathMax(0.0, ask - bid);

   // HFM Cent (dan MT5 pada umumnya) mengeksekusi SL/TP pada harga penutupan posisi:
   //   BUY  ditutup di BID (sama dengan harga chart)
   //   SELL ditutup di ASK (harga chart + spread)
   // Karena itu level SL/TP dihitung dari harga sisi penutupan tersebut, bukan dari
   // harga entry order. Tujuannya agar TP/SL tepat sejauh input dari harga yang
   // benar-benar memicu penutupan, sehingga tidak terasa "keseret" spread.
   double closeSide = (dir > 0 ? bid : ask);

   double reqTPDist = TPInputDistance();
   double reqSLDist = SLInputDistance();

   // Jarak minimum broker diukur dari harga sisi penutupan + 1 point.
   // TP diberi tambahan spread agar tetap di sisi profit dan lolos cek stop level
   // broker (BUY: TP harus di atas Ask; SELL: TP harus di bawah Bid).
   double minSLDist = g_minStopDist + g_point;
   double minTPDist = spread + g_minStopDist + g_point;
   double effSLDist = MathMax(reqSLDist, minSLDist);
   double effTPDist = MathMax(reqTPDist, minTPDist);
   bool   adjusted  = (effSLDist > reqSLDist + 1e-9 || effTPDist > reqTPDist + 1e-9);

   double sl = NormalizeDouble(dir > 0 ? closeSide - effSLDist : closeSide + effSLDist, g_digits);
   double tp = NormalizeDouble(dir > 0 ? closeSide + effTPDist : closeSide - effTPDist, g_digits);
   effSLDist = MathAbs(closeSide - sl);
   effTPDist = MathAbs(tp - closeSide);

   if(effSLDist <= 0.0 || effTPDist <= 0.0)
   {
      g_lastNote = "Jarak SL/TP tidak valid.";
      return false;
   }

   // Kerugian riil dari harga entry order ke SL ikut menghitung spread
   // (BUY entry di Ask, SELL entry di Bid), supaya auto lot tetap sesuai risiko.
   double riskDist = effSLDist + spread;

   double riskMoney = 0.0;
   string err = "";
   double lot = CalcLot(dir, entry, riskDist, riskMoney, err);
   if(lot <= 0.0)
   {
      g_lastNote = "Entry gagal: " + err;
      PrintFormat("Entry %s dibatalkan: %s", DirLabel(dir), err);
      return false;
   }

   // Pengaman: pastikan lot yang dikirim benar-benar lot tetap yang diminta.
   if(InpLotSize > 0.0)
   {
      double wantLot = NormalizeDouble(FloorLot(InpLotSize), g_lotDigits);
      if(MathAbs(lot - wantLot) > 1e-9)
      {
         g_lastNote = StringFormat("Entry dibatalkan: lot %.2f != lot tetap %.2f.",
                                   lot, wantLot);
         PrintFormat("Entry %s dibatalkan: lot %.4f tidak sama dengan InpLotSize %.4f.",
                     DirLabel(dir), lot, InpLotSize);
         return false;
      }
   }

   string cmt = InpComment + " " + (dir > 0 ? "B" : "S");
   if(StringLen(cmt) > 31)
      cmt = StringSubstr(cmt, 0, 31);

   bool ok = false;
   if(dir > 0)
      ok = trade.Buy(lot, _Symbol, 0.0, sl, tp, cmt);
   else
      ok = trade.Sell(lot, _Symbol, 0.0, sl, tp, cmt);

   if(!ok)
   {
      g_lastNote = StringFormat("Order gagal: retcode=%u %s",
                                trade.ResultRetcode(), trade.ResultRetcodeDescription());
      PrintFormat("ORDER %s GAGAL: retcode=%u (%s)",
                  DirLabel(dir), trade.ResultRetcode(), trade.ResultRetcodeDescription());
      return false;
   }

   g_tradesToday++;
   g_lastEffSLDist = effSLDist;
   g_lastEffTPDist = effTPDist;

   ulong ticket = 0;
   int   pdir   = 0;
   if(FindOpenPosition(ticket, pdir))
   {
      g_hadPosition       = true;
      g_trackedPositionId = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
   }

   double actualRiskPct = 0.0;
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(bal > 0.0)
      actualRiskPct = riskMoney / bal * 100.0;

   g_lastNote = StringFormat("ENTRY %s %.2f lot | TP %s / SL %s | risiko %.2f %s (%.2f%%)",
                             DirLabel(dir), lot, DistanceText(effTPDist), DistanceText(effSLDist),
                             riskMoney, AccountInfoString(ACCOUNT_CURRENCY), actualRiskPct);

   PrintFormat("ENTRY %s | %s %.2f lot @ %.5f | SL %.5f (%s) | TP %.5f (%s) | risiko %.2f %s (%.2f%%) | %s%s",
               DirLabel(dir), _Symbol, lot, entry, sl, DistanceText(effSLDist),
               tp, DistanceText(effTPDist), riskMoney, AccountInfoString(ACCOUNT_CURRENCY),
               actualRiskPct, reason,
               (adjusted ? " | SL/TP diperlebar ke jarak minimum broker" : ""));
   return true;
}

//+------------------------------------------------------------------+
//| Evaluasi setup yang menunggu retest + konfirmasi candle          |
//+------------------------------------------------------------------+
void EvaluateSetup(SMCSetup &s, const MqlRates &r[])
{
   if(!s.active)
      return;

   // Umur setup dan invalidasi selalu dihitung, termasuk saat cooldown
   // atau di luar sesi, supaya setup lama tidak menggantung.
   s.barsLeft--;
   if(s.barsLeft < 0)
   {
      g_lastNote = StringFormat("Setup %s %s kedaluwarsa (tidak ada retest).", DirLabel(s.dir), s.kind);
      ResetSetup(s);
      return;
   }

   double o = r[0].open;
   double h = r[0].high;
   double l = r[0].low;
   double c = r[0].close;
   double touchBuf = InpZoneTouchBufferPips * g_pip;

   bool   confirmed = false;
   string via       = "";

   if(s.dir > 0)
   {
      if(c < s.invalidation)
      {
         g_lastNote = StringFormat("Setup BUY %s batal: close %s < invalidasi %s.",
                                   s.kind, DoubleToString(c, g_digits),
                                   DoubleToString(s.invalidation, g_digits));
         ResetSetup(s);
         return;
      }

      // Retest zona + candle close bullish kembali di atas batas bawah zona.
      if(s.obValid && l <= s.obTop + touchBuf && c >= s.obBottom && c >= o)
      {
         confirmed = true;
         via       = "OB";
      }
      if(!confirmed && s.fvgValid && l <= s.fvgTop + touchBuf && c >= s.fvgBottom && c >= o)
      {
         confirmed = true;
         via       = "FVG";
      }
   }
   else
   {
      if(c > s.invalidation)
      {
         g_lastNote = StringFormat("Setup SELL %s batal: close %s > invalidasi %s.",
                                   s.kind, DoubleToString(c, g_digits),
                                   DoubleToString(s.invalidation, g_digits));
         ResetSetup(s);
         return;
      }

      // Retest zona + candle close bearish kembali di bawah batas atas zona.
      if(s.obValid && h >= s.obBottom - touchBuf && c <= s.obTop && c <= o)
      {
         confirmed = true;
         via       = "OB";
      }
      if(!confirmed && s.fvgValid && h >= s.fvgBottom - touchBuf && c <= s.fvgTop && c <= o)
      {
         confirmed = true;
         via       = "FVG";
      }
   }

   if(!confirmed)
      return;

   string both = ((s.obValid && s.fvgValid) ? " (OB+FVG aktif)" : "");
   string reason = StringFormat("SMC %s %s retest%s%s", s.kind, via, both,
                                (s.sweep ? " + liquidity sweep" : ""));

   if(OpenTrade(s.dir, reason))
      ResetSetup(s);
}

//+------------------------------------------------------------------+
//| Proses break struktur: buat setup POI baru                       |
//+------------------------------------------------------------------+
void HandleBreak(const MqlRates &r[], const bool bullish, const double brokenLevel)
{
   bool sweep = false;
   if(bullish)
      sweep = HasBullishSweep(r, InpSweepLookback, InpSweepPivotBars);
   else
      sweep = HasBearishSweep(r, InpSweepLookback, InpSweepPivotBars);

   string kind;
   if(bullish)
      kind = (g_trend < 0 ? "CHoCH" : "BOS");
   else
      kind = (g_trend > 0 ? "CHoCH" : "BOS");

   int prevTrend = g_trend;
   g_trend = (bullish ? 1 : -1);

   // Mode flow hanya memakai arah struktur (g_trend) sebagai filter SMC;
   // tidak menunggu retest OB/FVG, sehingga entry jauh lebih sering.
   if(InpSignalMode == MODE_SMC_EMA_FLOW)
   {
      ResetSetup(g_buySetup);
      ResetSetup(g_sellSetup);
      g_lastNote = StringFormat("Struktur SMC: %s %s di %s%s.",
                                (bullish ? "BULLISH" : "BEARISH"), kind,
                                DoubleToString(brokenLevel, g_digits),
                                (sweep ? " + liquidity sweep" : ""));
      PrintFormat("STRUKTUR SMC: %s %s | break level %.5f | sweep %s | flow EMA akan mengikuti arah ini",
                  (bullish ? "BULLISH" : "BEARISH"), kind, brokenLevel, (sweep ? "YA" : "tidak"));
      return;
   }

   SMCSetup fresh;
   ResetSetup(fresh);
   fresh.dir   = (bullish ? 1 : -1);
   fresh.kind  = kind;
   fresh.sweep = sweep;

   if(InpRequireLiquiditySweep && !sweep)
   {
      // Arah struktur sudah berubah: setup lama ke dua arah tidak relevan.
      ResetSetup(g_buySetup);
      ResetSetup(g_sellSetup);
      g_lastNote = StringFormat("Break %s %s diabaikan: tidak ada liquidity sweep dalam %d bar.",
                                (bullish ? "bullish" : "bearish"), kind, InpSweepLookback);
      PrintFormat("BREAK %s %s di %.5f diabaikan (syarat sweep aktif, sweep tidak ditemukan).",
                  (bullish ? "BULLISH" : "BEARISH"), kind, brokenLevel);
      return;
   }

   if(InpUseOrderBlock)
   {
      if(bullish)
         fresh.obValid = FindBullishOB(r, InpOBLookback, fresh.obTop, fresh.obBottom);
      else
         fresh.obValid = FindBearishOB(r, InpOBLookback, fresh.obTop, fresh.obBottom);
   }

   if(InpUseFVG)
   {
      if(bullish)
         fresh.fvgValid = FindBullishFVG(r, InpFVGLookback, fresh.fvgTop, fresh.fvgBottom);
      else
         fresh.fvgValid = FindBearishFVG(r, InpFVGLookback, fresh.fvgTop, fresh.fvgBottom);
   }

   if(!fresh.obValid && !fresh.fvgValid)
   {
      ResetSetup(g_buySetup);
      ResetSetup(g_sellSetup);
      g_lastNote = StringFormat("Break %s %s tanpa POI valid; setup dilewati.",
                                (bullish ? "bullish" : "bearish"), kind);
      PrintFormat("BREAK %s %s di %.5f: tidak ada OB/FVG valid dalam lookback.",
                  (bullish ? "BULLISH" : "BEARISH"), kind, brokenLevel);
      return;
   }

   double invBuf = InpInvalidationBufferPips * g_pip;
   if(bullish)
   {
      double lowLimit = DBL_MAX;
      if(fresh.obValid)
         lowLimit = MathMin(lowLimit, fresh.obBottom);
      if(fresh.fvgValid)
         lowLimit = MathMin(lowLimit, fresh.fvgBottom);
      fresh.invalidation = lowLimit - invBuf;
   }
   else
   {
      double highLimit = -DBL_MAX;
      if(fresh.obValid)
         highLimit = MathMax(highLimit, fresh.obTop);
      if(fresh.fvgValid)
         highLimit = MathMax(highLimit, fresh.fvgTop);
      fresh.invalidation = highLimit + invBuf;
   }

   fresh.active   = true;
   fresh.barsLeft = InpSetupExpiryBars;

   if(bullish)
   {
      g_buySetup = fresh;
      ResetSetup(g_sellSetup);
   }
   else
   {
      g_sellSetup = fresh;
      ResetSetup(g_buySetup);
   }

   string extra = (prevTrend != 0 && prevTrend != fresh.dir ? " (perubahan arah struktur)" : "");
   g_lastNote = StringFormat("Setup %s %s%s | POI %s | zona %s | inv %s",
                             DirLabel(fresh.dir), fresh.kind, (sweep ? " + Sweep" : ""),
                             PoiLabel(fresh), SetupZoneText(fresh),
                             DoubleToString(fresh.invalidation, g_digits));

   PrintFormat("SETUP %s | %s%s%s | break level %.5f | POI %s | zona %s | invalidation %.5f | expiry %d bar",
               DirLabel(fresh.dir), fresh.kind, (sweep ? " + liquidity sweep" : ""), extra,
               brokenLevel, PoiLabel(fresh), SetupZoneText(fresh),
               fresh.invalidation, InpSetupExpiryBars);
}

//+------------------------------------------------------------------+
//| Cari break struktur pada bar yang baru saja close                |
//+------------------------------------------------------------------+
void ScanForBreaks(const MqlRates &r[])
{
   double sh = 0.0, sl = 0.0;
   int    shIdx = -1, slIdx = -1;

   bool hasSH = FindRecentSwingHigh(r, InpSwingStrength, InpStructureLookback, sh, shIdx);
   bool hasSL = FindRecentSwingLow(r, InpSwingStrength, InpStructureLookback, sl, slIdx);

   double tol = g_point * 0.5;
   bool bullBreak = (hasSH && r[0].close > sh + tol && r[1].close <= sh + tol);
   bool bearBreak = (hasSL && r[0].close < sl - tol && r[1].close >= sl - tol);

   // Outside bar yang menembus high dan low sekaligus: ikuti arah body.
   if(bullBreak && bearBreak)
   {
      if(r[0].close >= r[0].open)
         bearBreak = false;
      else
         bullBreak = false;
   }

   if(bullBreak)
      HandleBreak(r, true, sh);
   else if(bearBreak)
      HandleBreak(r, false, sl);
}

//+------------------------------------------------------------------+
//| EMA M1: nilai dari bar yang sudah close (tidak repaint)         |
//+------------------------------------------------------------------+
bool UpdateEMAValues()
{
   if(g_hEMAFast == INVALID_HANDLE || g_hEMASlow == INVALID_HANDLE || g_hEMATrend == INVALID_HANDLE)
      return false;

   double f[], s[], t[];
   ArraySetAsSeries(f, true);
   ArraySetAsSeries(s, true);
   ArraySetAsSeries(t, true);

   if(CopyBuffer(g_hEMAFast, 0, 1, 3, f) < 3)
      return false;
   if(CopyBuffer(g_hEMASlow, 0, 1, 3, s) < 3)
      return false;
   if(CopyBuffer(g_hEMATrend, 0, 1, 3, t) < 3)
      return false;

   g_emaF0 = f[0];
   g_emaF1 = f[1];
   g_emaS0 = s[0];
   g_emaS1 = s[1];
   g_emaT0 = t[0];
   return (g_emaF0 > 0.0 && g_emaS0 > 0.0 && g_emaT0 > 0.0);
}

//+------------------------------------------------------------------+
//| Arah flow: EMA stack + slope + close vs EMA trend + bias SMC     |
//+------------------------------------------------------------------+
int GetFlowDirection()
{
   if(!g_emaReady || ArraySize(g_rates) < 2)
      return 0;

   double c = g_rates[0].close;

   // BUY : EMA fast > EMA slow, EMA fast naik, close di atas EMA trend.
   // SELL: EMA fast < EMA slow, EMA fast turun, close di bawah EMA trend.
   bool buy  = (g_emaF0 > g_emaS0) && (g_emaF0 > g_emaF1) && (c > g_emaT0);
   bool sell = (g_emaF0 < g_emaS0) && (g_emaF0 < g_emaF1) && (c < g_emaT0);
   if(buy == sell)
      return 0;

   int dir = (buy ? 1 : -1);
   if(!InpRequireSMCBias)
      return dir;

   // Sebelum break pertama terdeteksi (misal EA baru dipasang), ikuti EMA.
   if(g_trend == 0)
      return dir;

   // Setelah itu entry hanya searah struktur SMC terakhir (BOS/CHoCH).
   return (g_trend == dir ? dir : 0);
}

string FlowDirLabel(const int d)
{
   if(d > 0)
      return "BUY";
   if(d < 0)
      return "SELL";
   return "TUNGGU";
}

// Konfirmasi tick: harga saat ini harus di sisi EMA fast yang benar.
bool TickConfirmsFlow(const int dir)
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0 || g_emaF0 <= 0.0)
      return false;
   if(dir > 0)
      return (bid >= g_emaF0);
   if(dir < 0)
      return (ask <= g_emaF0);
   return false;
}

string FlowReason()
{
   string struktur = "NETRAL";
   if(g_trend > 0)
      struktur = "BULLISH";
   else if(g_trend < 0)
      struktur = "BEARISH";
   return StringFormat("SMC+EMA flow: EMA(%d/%d/%d) %s, close%sEMA%d, struktur %s, tick di sisi EMA%d",
                       InpEMAFast, InpEMASlow, InpEMATrend,
                       (g_emaF0 > g_emaS0 ? "bullish" : "bearish"),
                       (g_rates[0].close > g_emaT0 ? ">" : "<"), InpEMATrend,
                       struktur, InpEMAFast);
}

//+------------------------------------------------------------------+
//| Evaluasi entry flow pada setiap tick (hanya saat tidak ada posisi)|
//+------------------------------------------------------------------+
void TryFlowEntry()
{
   if(InpSignalMode != MODE_SMC_EMA_FLOW)
      return;
   if(!g_emaReady || g_flowDir == 0)
      return;
   if(CountOpenPositions() > 0)
      return;

   datetime bar = iTime(_Symbol, PERIOD_M1, 0);
   if(bar <= 0)
      return;
   if(InpOneEntryPerBar && g_lastEntryBar == bar)
      return;
   // Setelah satu percobaan gagal di bar ini (spread/margin/cooldown/filter),
   // jangan spam order tiap tick; coba lagi di bar M1 berikutnya.
   if(g_lastFailedEntryBar == bar)
      return;
   if(!TickConfirmsFlow(g_flowDir))
      return;

   string before = g_lastNote;
   if(OpenTrade(g_flowDir, FlowReason()))
   {
      g_lastEntryBar = bar;
      UpdatePanel();
   }
   else
   {
      g_lastFailedEntryBar = bar;
      if(g_lastNote != before)
         UpdatePanel();
   }
}

//+------------------------------------------------------------------+
//| Panel info di chart                                              |
//+------------------------------------------------------------------+
string SetupSummary(const SMCSetup &s)
{
   if(!s.active)
      return "-";
   return StringFormat("%s %s%s | zona %s | inv %s | sisa %d bar",
                       s.kind, PoiLabel(s), (s.sweep ? " + Sweep" : ""),
                       SetupZoneText(s), DoubleToString(s.invalidation, g_digits),
                       MathMax(0, s.barsLeft));
}

void UpdatePanel()
{
   if(!InpShowPanel)
      return;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spreadPrice = MathMax(0.0, ask - bid);
   double spreadValue = SpreadInUnit(spreadPrice);
   string ccy = AccountInfoString(ACCOUNT_CURRENCY);

   ulong ticket = 0;
   int   pdir   = 0;
   string posText = "TIDAK ADA";
   if(FindOpenPosition(ticket, pdir))
   {
      double vol    = PositionGetDouble(POSITION_VOLUME);
      double profit = PositionGetDouble(POSITION_PROFIT);
      posText = StringFormat("%s %.2f lot | floating P/L %.2f %s",
                             DirLabel(pdir), vol, profit, ccy);
   }

   string trendText = "NETRAL";
   if(g_trend > 0)
      trendText = "BULLISH";
   else if(g_trend < 0)
      trendText = "BEARISH";

   string coolText = "tidak";
   if(TimeCurrent() < g_cooldownUntil)
      coolText = TimeToString(g_cooldownUntil, TIME_MINUTES);

   string lotText;
   if(InpLotSize > 0.0)
      lotText = StringFormat("Lot tetap %.2f (auto risk nonaktif)", InpLotSize);
   else
      lotText = StringFormat("Auto lot: risiko %.2f%% balance (%s)", InpRiskPercent, ccy);

   double reqTP   = TPInputDistance();
   double reqSL   = SLInputDistance();
   double minSL   = g_minStopDist + g_point;
   double minTP   = spreadPrice + g_minStopDist + g_point;
   string modeTxt = (InpSignalMode == MODE_SMC_EMA_FLOW ? "SMC + EMA FLOW" : "SMC POI RETEST");

   string txt = "=== SMC + EMA SCALPER CENT v2.02 ===\n";
   txt += StringFormat("Simbol: %s | Chart: %s | Sinyal: M1 | Magic: %d | Mode: %s\n",
                       _Symbol, EnumToString(_Period), InpMagic, modeTxt);
   txt += StringFormat("Harga: %s / %s | Spread: %s (maks %s)\n",
                       DoubleToString(bid, g_digits), DoubleToString(ask, g_digits),
                       UnitValueText(spreadValue), UnitValueText(InpMaxSpreadValue));
   txt += StringFormat("TP/SL: %s / %s | TP = %.2f x SL | Min broker: SL %s, TP %s\n",
                       DistanceText(reqTP), DistanceText(reqSL),
                       (reqSL > 0.0 ? reqTP / reqSL : 0.0),
                       DistanceText(minSL), DistanceText(minTP));
   txt += "Trigger SL/TP: BUY di Bid (chart), SELL di Ask (chart+spread); level dihitung dari harga trigger.\n";
   txt += StringFormat("Balance: %.2f %s | %s\n", AccountInfoDouble(ACCOUNT_BALANCE), ccy, lotText);
   txt += StringFormat("Posisi: %s\n", posText);
   txt += StringFormat("Entry hari ini: %d / %d | Cooldown s/d: %s | Sesi: %s\n",
                       g_tradesToday, InpMaxTradesPerDay, coolText,
                       (IsSessionAllowed() ? "AKTIF" : "TUTUP"));

   if(InpSignalMode == MODE_SMC_EMA_FLOW)
   {
      string emaTxt = "belum siap";
      if(g_emaReady)
         emaTxt = StringFormat("fast %s | slow %s | trend %s",
                               DoubleToString(g_emaF0, g_digits),
                               DoubleToString(g_emaS0, g_digits),
                               DoubleToString(g_emaT0, g_digits));
      txt += StringFormat("EMA(%d/%d/%d): %s\n", InpEMAFast, InpEMASlow, InpEMATrend, emaTxt);
      txt += StringFormat("Flow EMA+SMC: %s | Struktur SMC: %s\n",
                          FlowDirLabel(g_flowDir), trendText);
      txt += "Aturan flow: BUY = EMA fast>slow, EMA fast naik, close>EMA trend, struktur SMC bullish.\n";
      txt += "             SELL = kebalikannya. Sinyal dicek tiap tick, satu posisi.\n";
      txt += StringFormat("Maks 1 entry per bar M1: %s | Tutup jika arah berbalik: %s\n",
                          (InpOneEntryPerBar ? "YA" : "TIDAK"),
                          (InpCloseOnOpposite ? "YA" : "TIDAK"));
   }
   else
   {
      txt += StringFormat("Struktur terakhir: %s\n", trendText);
      txt += "Setup BUY : " + SetupSummary(g_buySetup) + "\n";
      txt += "Setup SELL: " + SetupSummary(g_sellSetup) + "\n";
      txt += "Aturan retest: BOS/CHoCH -> OB/FVG -> retest + konfirmasi candle M1.\n";
   }

   txt += "Status: " + g_lastNote + "\n";
   txt += "Tekan tombol EA OFF untuk menghentikan entry otomatis (posisi lama dikelola SL/TP).";

   Comment(txt);
}

//+------------------------------------------------------------------+
//| New bar M1                                                       |
//+------------------------------------------------------------------+
void OnNewBar()
{
   UpdateTradesToday();
   TrackOpenPosition();

   int need = InpStructureLookback + InpSwingStrength + 10;
   need = MathMax(need, InpSweepLookback + InpSweepPivotBars + 5);
   need = MathMax(need, InpOBLookback + 5);
   need = MathMax(need, InpFVGLookback + 5);
   need = MathMax(need, InpEMATrend + 20);

   int copied = CopyClosedRates(g_rates, need);
   int minNeeded = MathMax(InpStructureLookback + 5, InpSwingStrength * 2 + 5);
   minNeeded = MathMax(minNeeded, InpEMATrend + 5);
   if(copied < minNeeded)
   {
      g_lastNote = StringFormat("Data M1 belum cukup (%d bar). Menunggu histori.",
                                copied);
      UpdatePanel();
      return;
   }

   g_emaReady = UpdateEMAValues();

   //-----------------------------------------------------------------
   // MODE DEFAULT: SMC + EMA flow (frekuensi tinggi)
   //-----------------------------------------------------------------
   if(InpSignalMode == MODE_SMC_EMA_FLOW)
   {
      // Update struktur SMC lebih dulu, termasuk saat masih ada posisi.
      ScanForBreaks(g_rates);
      g_flowDir = (g_emaReady ? GetFlowDirection() : 0);

      if(!g_emaReady)
      {
         g_lastNote = "EMA belum siap; menunggu data/handle EMA M1.";
         UpdatePanel();
         return;
      }

      ulong ticket = 0;
      int   pdir   = 0;
      if(FindOpenPosition(ticket, pdir))
      {
         if(InpCloseOnOpposite && g_flowDir != 0 && g_flowDir != pdir)
         {
            string note = StringFormat("Arah EMA+SMC berbalik ke %s; posisi %s ditutup.",
                                       FlowDirLabel(g_flowDir), DirLabel(pdir));
            if(trade.PositionClose(ticket))
            {
               Print("CLOSE OPPOSITE | ", note);
               TrackOpenPosition(); // hitung net P/L + cooldown
               g_lastNote = note;
            }
            else
            {
               g_lastNote = StringFormat("Gagal menutup posisi: retcode=%u %s",
                                         trade.ResultRetcode(), trade.ResultRetcodeDescription());
               PrintFormat("CLOSE OPPOSITE GAGAL: retcode=%u (%s)",
                           trade.ResultRetcode(), trade.ResultRetcodeDescription());
            }
         }
         else
         {
            g_lastNote = StringFormat("Posisi %s aktif | flow %s | menunggu TP/SL atau sinyal balik.",
                                      DirLabel(pdir), FlowDirLabel(g_flowDir));
         }
      }
      else
      {
         if(g_flowDir == 0)
            g_lastNote = "Flow EMA+SMC belum searah; menunggu bar M1 berikutnya.";
         else
            g_lastNote = StringFormat("Flow %s aktif; cek entry tiap tick (maks 1/bar M1: %s).",
                                      FlowDirLabel(g_flowDir),
                                      (InpOneEntryPerBar ? "YA" : "TIDAK"));
      }

      UpdatePanel();
      return;
   }

   //-----------------------------------------------------------------
   // MODE SELEKTIF: SMC POI retest (perilaku v1)
   //-----------------------------------------------------------------
   if(CountOpenPositions() > 0)
   {
      ResetSetup(g_buySetup);
      ResetSetup(g_sellSetup);
      g_lastNote = "Posisi aktif; menunggu SL/TP tersentuh.";
      UpdatePanel();
      return;
   }

   // Filter entry (cooldown, sesi, batas harian, spread) diperiksa di OpenTrade().
   EvaluateSetup(g_buySetup, g_rates);
   if(CountOpenPositions() == 0)
      EvaluateSetup(g_sellSetup, g_rates);

   if(CountOpenPositions() == 0)
      ScanForBreaks(g_rates);

   UpdatePanel();
}

//+------------------------------------------------------------------+
//| Event handlers                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   g_point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(g_point <= 0.0 || g_digits < 0)
   {
      Print("INIT GAGAL: point/digits simbol tidak valid.");
      return INIT_FAILED;
   }

   // Validasi input utama
   if(InpMagic <= 0)
   {
      Print("INIT GAGAL: InpMagic harus > 0.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpTPValue <= 0.0 || InpSLValue <= 0.0)
   {
      Print("INIT GAGAL: InpTPValue dan InpSLValue harus > 0.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpPipSizeOverride < 0.0)
   {
      Print("INIT GAGAL: InpPipSizeOverride tidak boleh negatif.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpEMAFast < 2 || InpEMASlow <= InpEMAFast || InpEMATrend <= InpEMASlow)
   {
      Print("INIT GAGAL: EMA harus memenuhi 2 <= InpEMAFast < InpEMASlow < InpEMATrend.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpLotSize < 0.0)
   {
      Print("INIT GAGAL: InpLotSize tidak boleh negatif (0 = auto lot).");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpLotSize == 0.0 && InpRiskPercent <= 0.0)
   {
      Print("INIT GAGAL: InpRiskPercent harus > 0 saat InpLotSize = 0.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpLotSize > 0.0 && InpRiskPercent <= 0.0)
   {
      // tidak fatal, risk percent diabaikan untuk fixed lot
   }
   if(InpMaxMarginPercent <= 0.0 || InpMaxMarginPercent > 100.0)
   {
      Print("INIT GAGAL: InpMaxMarginPercent harus di antara 0 dan 100.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpDeviationPoints < 0)
   {
      Print("INIT GAGAL: InpDeviationPoints tidak boleh negatif.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpSwingStrength < 1)
   {
      Print("INIT GAGAL: InpSwingStrength minimal 1.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpStructureLookback < InpSwingStrength * 2 + 5)
   {
      Print("INIT GAGAL: InpStructureLookback terlalu kecil untuk InpSwingStrength.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpOBLookback < 1 || InpFVGLookback < 2)
   {
      Print("INIT GAGAL: InpOBLookback minimal 1 dan InpFVGLookback minimal 2.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!InpUseOrderBlock && !InpUseFVG && InpSignalMode == MODE_SMC_POI_RETEST)
   {
      Print("INIT GAGAL: mode retest butuh minimal salah satu dari InpUseOrderBlock atau InpUseFVG.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpSetupExpiryBars < 1)
   {
      Print("INIT GAGAL: InpSetupExpiryBars minimal 1.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpSweepPivotBars < 1 || InpSweepLookback < 1)
   {
      Print("INIT GAGAL: InpSweepLookback dan InpSweepPivotBars minimal 1.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpZoneTouchBufferPips < 0.0 || InpInvalidationBufferPips < 0.0)
   {
      Print("INIT GAGAL: buffer pips tidak boleh negatif.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpMaxTradesPerDay < 1)
   {
      Print("INIT GAGAL: InpMaxTradesPerDay minimal 1.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpCooldownBarsAfterLoss < 0)
   {
      Print("INIT GAGAL: InpCooldownBarsAfterLoss tidak boleh negatif.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpMaxSpreadValue <= 0.0)
   {
      Print("INIT GAGAL: InpMaxSpreadValue harus > 0.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpSessionStartHour < 0 || InpSessionStartHour > 23 ||
      InpSessionEndHour < 0 || InpSessionEndHour > 23)
   {
      Print("INIT GAGAL: jam sesi harus 0-23.");
      return INIT_PARAMETERS_INCORRECT;
   }

   // Ukuran pip: 5/3 digit = 10 point; 4/2 digit = 1 point.
   if(InpPipSizeOverride > 0.0)
      g_pip = InpPipSizeOverride;
   else if(g_digits == 3 || g_digits == 5)
      g_pip = g_point * 10.0;
   else
      g_pip = g_point;

   if(g_pip <= 0.0)
   {
      Print("INIT GAGAL: ukuran pip tidak valid.");
      return INIT_FAILED;
   }

   g_minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   g_maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   g_lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(g_lotStep <= 0.0)
      g_lotStep = 0.01;
   g_lotDigits = VolumeDigits(g_lotStep);

   if(InpLotSize > 0.0)
   {
      double fixedNorm = FloorLot(InpLotSize);
      if(fixedNorm < g_minLot - 1e-9 || fixedNorm > g_maxLot + 1e-9)
      {
         PrintFormat("INIT GAGAL: InpLotSize %.4f di luar rentang lot simbol (%.2f - %.2f, step %.4f).",
                     InpLotSize, g_minLot, g_maxLot, g_lotStep);
         return INIT_PARAMETERS_INCORRECT;
      }
      if(MathAbs(fixedNorm - InpLotSize) > 1e-9)
      {
         PrintFormat("PERHATIAN: InpLotSize %.4f dibulatkan ke bawah menjadi %.4f sesuai step lot %.4f simbol.",
                     InpLotSize, fixedNorm, g_lotStep);
      }
   }

   long stopLevelPts = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   g_minStopDist = (double)MathMax(0, (int)stopLevelPts) * g_point;

   // Peringatan (bukan error)
   double curSpread = MathMax(0.0, SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID));
   double reqTP     = TPInputDistance();
   double reqSL     = SLInputDistance();
   double minSLDist = g_minStopDist + g_point;
   double minTPDist = curSpread + g_minStopDist + g_point;

   if(reqSL < minSLDist - 1e-9 || reqTP < minTPDist - 1e-9)
      PrintFormat("PERHATIAN: SL/TP diminta (%s / %s) lebih kecil dari jarak minimum broker saat ini (SL min %s, TP min %s termasuk spread). Saat entry level akan dinaikkan otomatis dan rasio bisa berubah.",
                  DistanceText(reqSL), DistanceText(reqTP),
                  DistanceText(minSLDist), DistanceText(minTPDist));
   if(reqTP != reqSL)
      PrintFormat("INFO: TP %s, SL %s. Rasio TP/SL = %.2f (SL %.2f x TP).",
                  DistanceText(reqTP), DistanceText(reqSL), (reqSL > 0.0 ? reqTP / reqSL : 0.0),
                  (reqTP > 0.0 ? reqSL / reqTP : 0.0));
   if(InpSignalMode == MODE_SMC_EMA_FLOW)
      PrintFormat("INFO: Mode SMC + EMA FLOW. Entry dicek tiap tick; EMA %d/%d/%d; wajib SMC bias=%s; maks 1 entry/bar=%s; tutup jika arah berbalik=%s.",
                  InpEMAFast, InpEMASlow, InpEMATrend, (InpRequireSMCBias ? "YA" : "TIDAK"),
                  (InpOneEntryPerBar ? "YA" : "TIDAK"), (InpCloseOnOpposite ? "YA" : "TIDAK"));
   else
      Print("INFO: Mode SMC POI RETEST (selektif): BOS/CHoCH -> OB/FVG -> retest + konfirmasi candle.");

   if((ENUM_ACCOUNT_TRADE_MODE)AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO &&
      (ENUM_ACCOUNT_TRADE_MODE)AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_CONTEST)
      Print("INFO: Akun real terdeteksi. Uji dulu di akun demo/cent demo sebelum digunakan di dana nyata.");

   // Log mode lot secara eksplisit agar mudah diverifikasi di tab Experts.
   if(InpLotSize > 0.0)
      PrintFormat("LOT AKTIF: tetap %.2f (InpLotSize=%.2f, auto risk nonaktif) | lot simbol min %.2f, max %.2f, step %.4f",
                  InpLotSize, InpLotSize, g_minLot, g_maxLot, g_lotStep);
   else
      PrintFormat("LOT AKTIF: auto risiko %.2f%% balance | lot simbol min %.2f, max %.2f, step %.4f",
                  InpRiskPercent, g_minLot, g_maxLot, g_lotStep);

   PrintFormat("INIT OK v2.02: %s | %s | saldo %.2f %s | leverage 1:%d | pip %s | min stop %s | spread saat ini %s | TP %s | SL %s",
               _Symbol, EnumToString(_Period), AccountInfoDouble(ACCOUNT_BALANCE),
               AccountInfoString(ACCOUNT_CURRENCY),
               (int)AccountInfoInteger(ACCOUNT_LEVERAGE), DoubleToString(g_pip, g_digits),
               DistanceText(g_minStopDist), UnitValueText(SpreadInUnit(curSpread)),
               DistanceText(reqTP), DistanceText(reqSL));

   if(_Period != PERIOD_M1)
      Print("INFO: EA membaca data M1 secara langsung; chart bukan M1 tidak mengubah sinyal.");
   if(!InpUseSessionFilter)
      Print("INFO: Filter sesi NONAKTIF; EA dapat entry kapan saja selama pasar buka dan filter hari aktif.");

   // Handle EMA M1 (dipakai mode flow)
   g_hEMAFast  = iMA(_Symbol, PERIOD_M1, InpEMAFast, 0, MODE_EMA, PRICE_CLOSE);
   g_hEMASlow  = iMA(_Symbol, PERIOD_M1, InpEMASlow, 0, MODE_EMA, PRICE_CLOSE);
   g_hEMATrend = iMA(_Symbol, PERIOD_M1, InpEMATrend, 0, MODE_EMA, PRICE_CLOSE);
   if(g_hEMAFast == INVALID_HANDLE || g_hEMASlow == INVALID_HANDLE || g_hEMATrend == INVALID_HANDLE)
   {
      PrintFormat("INIT GAGAL: tidak bisa membuat handle EMA (error %d).", GetLastError());
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints((ulong)MathMax(0, InpDeviationPoints));
   trade.SetTypeFillingBySymbol(_Symbol);

   ResetSetup(g_buySetup);
   ResetSetup(g_sellSetup);
   ArraySetAsSeries(g_rates, true);

   g_lastBarTime       = 0;
   g_cooldownUntil     = 0;
   g_lastEntryBar      = 0;
   g_lastFailedEntryBar = 0;
   g_trend             = 0;
   g_hadPosition       = false;
   g_trackedPositionId = 0;
   g_dayStart          = StartOfDay(TimeCurrent());
   g_tradesToday       = CountEntriesToday(g_dayStart);
   g_emaF0             = 0.0;
   g_emaF1             = 0.0;
   g_emaS0             = 0.0;
   g_emaS1             = 0.0;
   g_emaT0             = 0.0;
   g_flowDir           = 0;
   g_emaReady          = false;

   ulong ticket = 0;
   int   pdir   = 0;
   if(FindOpenPosition(ticket, pdir))
   {
      g_hadPosition       = true;
      g_trackedPositionId = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      PrintFormat("INFO: Posisi EA sudah terbuka (#%s, %s). Entry baru menunggu posisi ditutup.",
                  IntegerToString((long)g_trackedPositionId), DirLabel(pdir));
   }

   g_lastNote = StringFormat("EA aktif. Entry hari ini: %d/%d. Menunggu data M1/EMA siap.",
                             g_tradesToday, InpMaxTradesPerDay);
   UpdatePanel();
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   Comment("");
   if(g_hEMAFast != INVALID_HANDLE)
      IndicatorRelease(g_hEMAFast);
   if(g_hEMASlow != INVALID_HANDLE)
      IndicatorRelease(g_hEMASlow);
   if(g_hEMATrend != INVALID_HANDLE)
      IndicatorRelease(g_hEMATrend);
   PrintFormat("EA dihentikan (reason=%d).", reason);
}

void OnTick()
{
   datetime barTime = iTime(_Symbol, PERIOD_M1, 0);
   if(barTime <= 0)
      return;

   if(barTime != g_lastBarTime)
   {
      g_lastBarTime = barTime;
      OnNewBar();
   }

   // Mode flow: sinyal dievaluasi pada setiap tick selama tidak ada posisi.
   if(InpSignalMode == MODE_SMC_EMA_FLOW)
   {
      // Bila handle EMA baru siap di tengah bar, langsung pakai tanpa menunggu bar berikutnya.
      if(!g_emaReady && ArraySize(g_rates) > 2)
      {
         g_emaReady = UpdateEMAValues();
         if(g_emaReady)
            g_flowDir = GetFlowDirection();
      }
      TryFlowEntry();
   }
}
//+------------------------------------------------------------------+
