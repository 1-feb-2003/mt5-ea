//+------------------------------------------------------------------+
//| Algo Strategy Lab — XAUUSD M1 Scalper & Recovery (HFM Cent)      |
//+------------------------------------------------------------------+
#property strict
#property version   "3.05"
#property description "EA scalping & basket recovery XAUUSD M1 khusus HFM Cent dengan filter EMA, RSI, ATR, ADX (18/22/25), tren M5, break-even, trailing, dan proteksi risiko."

#include <Trade\Trade.mqh>
CTrade trade;

enum ENUM_ADX_REGIME_MODE
  {
   ADX_LOOSE_18    = 0, // ADX >= 18.0 (Lebih banyak sinyal M1)
   ADX_MODERATE_22 = 1, // ADX >= 22.0 (Menengah)
   ADX_STRICT_25   = 2  // ADX >= 25.0 (Lebih ketat / anti-sideways)
  };

//--- 1. Pengaturan Utama & Order
input group "=== 1. Pengaturan Utama & Order ==="
input double          InpLots                    = 0.05;      // Lot dasar (HFM Cent: 1 lot = 1 oz XAUUSD)
input int             InpMagic                   = 900003;    // Magic Number unik EA
input int             InpSL                      = 220;       // Stop Loss per posisi (points) [0 = nonaktif]
input int             InpTP                      = 1020;      // Take Profit per posisi (points) [0 = nonaktif]
input int             InpSlippagePoints          = 30;        // Toleransi slippage (points)

//--- 2. Filter Sinyal Scalping M1 & Multi-Timeframe
input group "=== 2. Filter Sinyal M1 & Tren ==="
input ENUM_TIMEFRAMES InpSignalTF               = PERIOD_M1; // Timeframe scalping utama
input int             InpFastEMA                 = 13;        // Periode EMA Cepat (responsif M1)
input int             InpSlowEMA                 = 34;        // Periode EMA Lambat (arah mikro M1)
input double          InpMinEMASpreadPoints        = 15.0;      // Jarak minimum EMA Cepat & EMA Lambat (points) [0 = nonaktif]
input double          InpMaxDistFromFastEMA      = 250.0;     // Maksimum jarak close candle dari EMA Cepat (points) [0 = nonaktif]
input bool            InpRequireFreshCross       = false;     // true = wajib crossover baru, false = selaras tren + momentum
input int             InpRSIPeriod               = 6;         // Periode RSI cepat untuk M1
input double          InpAntiSidewaysRSIBuy      = 55.0;      // Level minimum RSI BUY
input double          InpAntiSidewaysRSISell     = 45.0;      // Level maksimum RSI SELL
input double          InpRSIMaxBuy               = 78.0;      // Batas atas RSI agar tidak BUY di pucuk ekstrem
input double          InpRSIMinSell              = 22.0;      // Batas bawah RSI agar tidak SELL di dasar ekstrem
input int             InpATRPeriod               = 14;        // Periode ATR
input double          InpMinATRPoints            = 40.0;      // Batas minimum ATR (points) — hindari pasar sepi
input double          InpMaxATRPoints            = 950.0;     // Batas maksimum ATR (points) — hindari spike ekstrem
input bool            InpUseADXFilter            = true;      // Aktifkan filter kekuatan tren ADX
input int             InpADXPeriod               = 14;        // Periode ADX
input ENUM_ADX_REGIME_MODE InpADXRegimeMode    = ADX_LOOSE_18; // Mode level ADX (18.0 / 22.0 / 25.0)
input double          InpWeakADXLevel            = 18.0;      // Level ADX longgar (18.0)
input double          InpModerateADXLevel         = 22.0;      // Level ADX menengah (22.0)
input double          InpMinADXLevel             = 25.0;      // Level ADX ketat (25.0) — hindari pasar lemah / sideways
input bool            InpUseHTFTrendFilter       = true;      // Aktifkan filter tren timeframe lebih tinggi
input ENUM_TIMEFRAMES InpTrendTF                 = PERIOD_M5; // Timeframe filter tren (disarankan M5 untuk scalper M1)
input int             InpTrendEMAPeriod          = 50;        // Periode EMA filter tren

//--- 3. Manajemen Lot & Risiko
input group "=== 3. Manajemen Lot & Risiko ==="
input bool            InpUseFixedLot             = true;      // true = Lot Tetap, false = Persentase Risiko per SL
input double          InpRiskPercent             = 1.0;       // Risiko per posisi (% dari balance) jika pakai lot dinamis
input double          InpMaxLot                  = 5.00;      // Batas maksimum lot per posisi

//--- 4. Target Profit & Batas Rugi (Sesuaikan Satuan Akun Cent Anda)
input group "=== 4. Target Siklus & Harian ==="
input double          InpCycleProfitUSD          = 10000;     // Target profit mengambang per siklus basket
input double          InpDailyProfitUSD          = 10000;     // Target profit harian
input bool            InpStopAfterDailyTarget    = true;      // Berhenti buka posisi baru setelah target harian tercapai
input double          InpDailyLossUSD            = 30.00;     // Batas rugi harian maksimum

//--- 5. Pengaturan Basket Recovery & Filter Eksekusi
input group "=== 5. Basket Recovery & Filter Eksekusi ==="
input int             InpMaxPositions            = 1000;      // Maksimum jumlah posisi dalam satu siklus basket
input int             InpRecoveryStepPoints      = 300;       // Jarak minimum recovery dari posisi terakhir (points)
input bool            InpDynamicStepByATR        = true;      // Sesuaikan jarak recovery dengan volatilitas ATR
input double          InpATRStepFactor           = 0.90;      // Pengali ATR untuk jarak recovery dinamis
input double          InpRecoveryMultiplier      = 1.35;      // Pengali lot untuk posisi recovery (lebih aman untuk M1)
input bool            InpAllowBuy                = true;      // Izinkan sinyal BUY
input bool            InpAllowSell               = true;      // Izinkan sinyal SELL
input bool            InpOneDirectionPerCycle    = true;      // Satu arah saja per siklus basket
input int             InpCooldownSeconds         = 12;        // Jeda minimum antar eksekusi order (detik)
input int             InpMaxSpreadPoints         = 70;        // Spread maksimum yang diizinkan (points)

//--- 6. Filter Jam Trading (Jam Server Broker)
input group "=== 6. Filter Jam Trading ==="
input bool            InpUseSessionFilter        = false;     // Aktifkan filter jam trading
input int             InpStartHour               = 7;         // Jam mulai (0-23)
input int             InpEndHour                 = 23;        // Jam selesai (0-23)

//--- 7. Break-Even & Trailing Stop
input group "=== 7. Break-Even & Trailing Stop ==="
input bool            InpUseBreakEven            = true;      // Pindahkan SL ke break-even saat profit mencapai pemicu
input int             InpBETriggerPoints         = 110;       // Profit minimum untuk aktifkan break-even (points)
input int             InpBELockPoints            = 25;        // Kunci profit kecil di atas/bawah harga masuk (points)
input bool            InpUseTrailing             = true;      // Aktifkan trailing stop
input int             InpTrailStartPoints        = 150;       // Profit minimum untuk mulai trailing (points)
input int             InpTrailStepPoints         = 80;        // Jarak trailing SL dari harga saat ini (points)

//--- 8. Proteksi Darurat Equity & Drawdown
input group "=== 8. Proteksi Darurat ==="
input bool            InpCloseAllIfEquityBelowBalance = false; // Tutup semua jika Equity turun di bawah Balance
input double          InpEquityBufferUSD         = 0.0;       // Toleransi selisih Equity vs Balance
input bool            InpCloseAllIfCycleDrawdownUSDExceeded = true; // Tutup paksa jika floating rugi siklus melebihi batas
input double          InpMaxCycleDrawdownUSD     = 25.00;     // Batas rugi mengambang maksimum per siklus

//--- Variabel Global & Handle Indikator
int      g_handleFastEMA  = INVALID_HANDLE;
int      g_handleSlowEMA  = INVALID_HANDLE;
int      g_handleRSI      = INVALID_HANDLE;
int      g_handleATR      = INVALID_HANDLE;
int      g_handleADX      = INVALID_HANDLE;
int      g_handleTrendEMA = INVALID_HANDLE;

datetime g_lastBarTime        = 0;
datetime g_lastEntryTime      = 0;
datetime g_dayStartTime       = 0;
double   g_dayStartBalance    = 0.0;
double   g_cycleStartBalance  = 0.0;
bool     g_dailyTargetReached = false;
bool     g_dailyLossReached   = false;
int      g_cycleDirection     = 0; // 1 = BUY, -1 = SELL, 0 = Tidak ada siklus aktif

//+------------------------------------------------------------------+
//| Fungsi Inisialisasi EA                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpStartHour < 0 || InpStartHour > 23 || InpEndHour < 0 || InpEndHour > 23)
     {
      Print("Error: Jam mulai dan jam selesai sesi harus berada di rentang 0-23.");
      return(INIT_PARAMETERS_INCORRECT);
     }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippagePoints);

   g_handleFastEMA = iMA(_Symbol, InpSignalTF, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
   g_handleSlowEMA = iMA(_Symbol, InpSignalTF, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
   g_handleRSI     = iRSI(_Symbol, InpSignalTF, InpRSIPeriod, PRICE_CLOSE);
   g_handleATR     = iATR(_Symbol, InpSignalTF, InpATRPeriod);

   if(InpUseADXFilter)
      g_handleADX = iADX(_Symbol, InpSignalTF, InpADXPeriod);

   if(InpUseHTFTrendFilter)
      g_handleTrendEMA = iMA(_Symbol, InpTrendTF, InpTrendEMAPeriod, 0, MODE_EMA, PRICE_CLOSE);

   if(g_handleFastEMA == INVALID_HANDLE ||
      g_handleSlowEMA == INVALID_HANDLE ||
      g_handleRSI     == INVALID_HANDLE ||
      g_handleATR     == INVALID_HANDLE ||
      (InpUseADXFilter && g_handleADX == INVALID_HANDLE) ||
      (InpUseHTFTrendFilter && g_handleTrendEMA == INVALID_HANDLE))
     {
      Print("Gagal membuat handle indikator. Periksa simbol, timeframe, dan histori harga.");
      return(INIT_FAILED);
     }

   ResetDailyReference();
   ResetCycleReference();
   SyncCycleStateWithPositions();

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Fungsi Deinisialisasi EA                                         |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_handleFastEMA  != INVALID_HANDLE) IndicatorRelease(g_handleFastEMA);
   if(g_handleSlowEMA  != INVALID_HANDLE) IndicatorRelease(g_handleSlowEMA);
   if(g_handleRSI      != INVALID_HANDLE) IndicatorRelease(g_handleRSI);
   if(g_handleATR      != INVALID_HANDLE) IndicatorRelease(g_handleATR);
   if(g_handleADX      != INVALID_HANDLE) IndicatorRelease(g_handleADX);
   if(g_handleTrendEMA != INVALID_HANDLE) IndicatorRelease(g_handleTrendEMA);

   Comment("");
  }

//+------------------------------------------------------------------+
//| Fungsi Utama OnTick                                              |
//+------------------------------------------------------------------+
void OnTick()
  {
   if(!IsXAUUSDChart())
     {
      Comment("Peringatan: EA ini dioptimalkan untuk XAUUSD / XAUUSDc (HFM Cent). Simbol aktif: ", _Symbol);
     }

   CheckNewDay();
   SyncCycleStateWithPositions();

   if(ManageRiskProtections())
     {
      Comment(BuildStatusText("Proteksi risiko aktif: semua posisi siklus ditutup."));
      return;
     }

   if(ManageCycleTargets())
     {
      Comment(BuildStatusText("Target profit tercapai: posisi ditutup."));
      return;
     }

   ApplyBreakEven();
   ApplyTrailingStops();

   if(g_dailyLossReached)
     {
      Comment(BuildStatusText("Batas rugi harian tercapai; trading dihentikan hingga hari berikutnya."));
      return;
     }

   if(g_dailyTargetReached && InpStopAfterDailyTarget)
     {
      Comment(BuildStatusText("Target profit harian tercapai; menunggu hari berikutnya."));
      return;
     }

   if(!IsNewBar())
     {
      Comment(BuildStatusText("Memantau posisi & menunggu candle M1 baru."));
      return;
     }

   if(!CanTradeNow())
     {
      Comment(BuildStatusText("Entry ditahan filter (spread, jeda waktu, sesi, atau target harian)."));
      return;
     }

   int totalPositions = CountOurPositions();

   if(totalPositions == 0)
     {
      int signal = GetSignal();
      if(signal == 0)
        {
         Comment(BuildStatusText("Belum ada sinyal scalping M1 yang valid."));
         return;
        }

      OpenInitialPosition(signal);
      Comment(BuildStatusText("Mencoba membuka posisi awal scalping."));
      return;
     }

   if(totalPositions < InpMaxPositions)
     {
      TryRecoveryEntry();
     }

   Comment(BuildStatusText("Mengelola posisi & recovery basket aktif."));
  }

//+------------------------------------------------------------------+
//| Fungsi Bantu (Helpers)                                           |
//+------------------------------------------------------------------+
bool IsXAUUSDChart()
  {
   string sym = _Symbol;
   StringToUpper(sym);
   return (StringFind(sym, "XAUUSD") >= 0 || StringFind(sym, "GOLD") >= 0);
  }

bool IsNewBar()
  {
   datetime times[];
   ArraySetAsSeries(times, true);
   if(CopyTime(_Symbol, InpSignalTF, 0, 1, times) < 1)
      return false;

   if(times[0] != g_lastBarTime)
     {
      g_lastBarTime = times[0];
      return true;
     }
   return false;
  }

void CheckNewDay()
  {
   MqlDateTime nowStruct, dayStruct;
   TimeToStruct(TimeCurrent(), nowStruct);
   TimeToStruct(g_dayStartTime, dayStruct);

   if(g_dayStartTime == 0 ||
      nowStruct.year != dayStruct.year ||
      nowStruct.mon  != dayStruct.mon  ||
      nowStruct.day  != dayStruct.day)
     {
      ResetDailyReference();
      g_dailyTargetReached = false;
      g_dailyLossReached   = false;
     }
  }

void ResetDailyReference()
  {
   g_dayStartTime    = TimeCurrent();
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
  }

void ResetCycleReference()
  {
   g_cycleStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_cycleDirection    = 0;
  }

void SyncCycleStateWithPositions()
  {
   int count = CountOurPositions();
   if(count == 0 && g_cycleDirection != 0)
     {
      ResetCycleReference();
     }
   else if(count > 0 && g_cycleDirection == 0)
     {
      g_cycleDirection = GetExistingBasketDirection();
     }
  }

int GetExistingBasketDirection()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
        {
         ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         return (type == POSITION_TYPE_BUY ? 1 : -1);
        }
     }
   return 0;
  }

bool IsWithinTradingSession()
  {
   if(!InpUseSessionFilter)
      return true;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int hour = dt.hour;

   if(InpStartHour <= InpEndHour)
      return (hour >= InpStartHour && hour < InpEndHour);
   else
      return (hour >= InpStartHour || hour < InpEndHour);
  }

bool CanTradeNow()
  {
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
      return false;
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
      return false;
   if(AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) == 0)
      return false;

   if(!IsWithinTradingSession())
      return false;

   int spreadPoints = (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(spreadPoints <= 0 || spreadPoints > InpMaxSpreadPoints)
      return false;

   if((TimeCurrent() - g_lastEntryTime) < InpCooldownSeconds)
      return false;

   double dailyProfit = AccountInfoDouble(ACCOUNT_BALANCE) - g_dayStartBalance;
   if(dailyProfit >= InpDailyProfitUSD)
     {
      g_dailyTargetReached = true;
      return false;
     }

   if(dailyProfit <= -InpDailyLossUSD)
     {
      g_dailyLossReached = true;
      return false;
     }

   return true;
  }

double GetEffectiveMinADX()
  {
   switch(InpADXRegimeMode)
     {
      case ADX_LOOSE_18:
         return InpWeakADXLevel;
      case ADX_MODERATE_22:
         return InpModerateADXLevel;
      case ADX_STRICT_25:
      default:
         return InpMinADXLevel;
     }
  }

int GetSignal()
  {
   double fast[3], slow[3], rsi[2], atr[2];
   MqlRates rates[];
   ArraySetAsSeries(fast, true);
   ArraySetAsSeries(slow, true);
   ArraySetAsSeries(rsi, true);
   ArraySetAsSeries(atr, true);
   ArraySetAsSeries(rates, true);

   if(CopyBuffer(g_handleFastEMA, 0, 0, 3, fast) < 3) return 0;
   if(CopyBuffer(g_handleSlowEMA, 0, 0, 3, slow) < 3) return 0;
   if(CopyBuffer(g_handleRSI,     0, 0, 2, rsi)  < 2) return 0;
   if(CopyBuffer(g_handleATR,     0, 0, 2, atr)  < 2) return 0;
   if(CopyRates(_Symbol, InpSignalTF, 0, 2, rates) < 2) return 0;

   double atrPoints = atr[1] / _Point;
   if(InpMinATRPoints > 0.0 && atrPoints < InpMinATRPoints)
      return 0;
   if(InpMaxATRPoints > 0.0 && atrPoints > InpMaxATRPoints)
      return 0;

   if(InpUseADXFilter)
     {
      double adx[2];
      ArraySetAsSeries(adx, true);
      if(CopyBuffer(g_handleADX, MAIN_LINE, 0, 2, adx) < 2) return 0;
      if(adx[1] < GetEffectiveMinADX())
         return 0;
     }

   if(InpMaxDistFromFastEMA > 0.0)
     {
      double distPoints = MathAbs(rates[1].close - fast[1]) / _Point;
      if(distPoints > InpMaxDistFromFastEMA)
         return 0;
     }

   bool htfBull = true;
   bool htfBear = true;

   if(InpUseHTFTrendFilter)
     {
      double htfEMA[2];
      ArraySetAsSeries(htfEMA, true);
      if(CopyBuffer(g_handleTrendEMA, 0, 0, 2, htfEMA) < 2) return 0;

      double htfClose = iClose(_Symbol, InpTrendTF, 1);
      htfBull = (htfClose > htfEMA[1]);
      htfBear = (htfClose < htfEMA[1]);
     }

   bool upTrend   = false;
   bool downTrend = false;

   if(InpRequireFreshCross)
     {
      upTrend   = (fast[1] > slow[1] && fast[2] <= slow[2]);
      downTrend = (fast[1] < slow[1] && fast[2] >= slow[2]);
     }
   else
     {
      bool bullishCandle = (rates[1].close > rates[1].open);
      bool bearishCandle = (rates[1].close < rates[1].open);

      upTrend   = (fast[1] > slow[1] && rates[1].close > fast[1] && bullishCandle);
      downTrend = (fast[1] < slow[1] && rates[1].close < fast[1] && bearishCandle);
     }

   double emaSpreadPoints = MathAbs(fast[1] - slow[1]) / _Point;
   bool validSpread = (InpMinEMASpreadPoints <= 0.0 || emaSpreadPoints >= InpMinEMASpreadPoints);

   bool fastRising  = (fast[1] >= fast[2]);
   bool fastFalling = (fast[1] <= fast[2]);

   if(InpAllowBuy && htfBull && upTrend && validSpread && fastRising &&
      rsi[1] >= InpAntiSidewaysRSIBuy && rsi[1] <= InpRSIMaxBuy)
      return 1;

   if(InpAllowSell && htfBear && downTrend && validSpread && fastFalling &&
      rsi[1] <= InpAntiSidewaysRSISell && rsi[1] >= InpRSIMinSell)
      return -1;

   return 0;
  }

void OpenInitialPosition(int direction)
  {
   double lot = CalculateLotSize(0);
   if(lot <= 0.0)
      return;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   double sl = 0.0;
   double tp = 0.0;

   if(direction > 0)
     {
      if(InpSL > 0) sl = NormalizeDouble(ask - InpSL * _Point, digits);
      if(InpTP > 0) tp = NormalizeDouble(ask + InpTP * _Point, digits);
      if(trade.Buy(lot, _Symbol, 0.0, sl, tp, "HFM_Cent_Scalp_BUY"))
        {
         g_lastEntryTime  = TimeCurrent();
         g_cycleDirection = 1;
        }
     }
   else if(direction < 0)
     {
      if(InpSL > 0) sl = NormalizeDouble(bid + InpSL * _Point, digits);
      if(InpTP > 0) tp = NormalizeDouble(bid - InpTP * _Point, digits);
      if(trade.Sell(lot, _Symbol, 0.0, sl, tp, "HFM_Cent_Scalp_SELL"))
        {
         g_lastEntryTime  = TimeCurrent();
         g_cycleDirection = -1;
        }
     }
  }

double GetEffectiveRecoveryStepPoints()
  {
   double step = (double)InpRecoveryStepPoints;
   if(!InpDynamicStepByATR)
      return step;

   double atr[2];
   ArraySetAsSeries(atr, true);
   if(CopyBuffer(g_handleATR, 0, 0, 2, atr) >= 2)
     {
      double atrPoints = atr[1] / _Point;
      step = MathMax(step, atrPoints * InpATRStepFactor);
     }
   return step;
  }

void TryRecoveryEntry()
  {
   if(InpOneDirectionPerCycle && g_cycleDirection == 0)
      return;

   double lastOpenPrice = GetLastPositionOpenPrice();
   if(lastOpenPrice <= 0.0)
      return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double currentPrice = (g_cycleDirection > 0 ? bid : ask);
   double adverseDistancePoints = 0.0;

   if(g_cycleDirection > 0)
      adverseDistancePoints = (lastOpenPrice - currentPrice) / _Point;
   else
      adverseDistancePoints = (currentPrice - lastOpenPrice) / _Point;

   double requiredStep = GetEffectiveRecoveryStepPoints();
   if(adverseDistancePoints < requiredStep)
      return;

   int totalPositions = CountOurPositions();
   double lot = CalculateLotSize(totalPositions);
   if(lot <= 0.0)
      return;

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double sl = 0.0;
   double tp = 0.0;

   if(g_cycleDirection > 0)
     {
      if(InpSL > 0) sl = NormalizeDouble(ask - InpSL * _Point, digits);
      if(InpTP > 0) tp = NormalizeDouble(ask + InpTP * _Point, digits);
      if(trade.Buy(lot, _Symbol, 0.0, sl, tp, "HFM_Cent_Rec_BUY_" + IntegerToString(totalPositions + 1)))
         g_lastEntryTime = TimeCurrent();
     }
   else
     {
      if(InpSL > 0) sl = NormalizeDouble(bid + InpSL * _Point, digits);
      if(InpTP > 0) tp = NormalizeDouble(bid - InpTP * _Point, digits);
      if(trade.Sell(lot, _Symbol, 0.0, sl, tp, "HFM_Cent_Rec_SELL_" + IntegerToString(totalPositions + 1)))
         g_lastEntryTime = TimeCurrent();
     }
  }

bool ManageCycleTargets()
  {
   int totalPositions = CountOurPositions();
   double openProfit  = GetOpenProfit();
   double dailyProfit = (AccountInfoDouble(ACCOUNT_BALANCE) - g_dayStartBalance) + openProfit;

   if(totalPositions > 0 && openProfit >= InpCycleProfitUSD)
     {
      CloseAllPositions();
      ResetCycleReference();
      return true;
     }

   if(dailyProfit >= InpDailyProfitUSD)
     {
      g_dailyTargetReached = true;
      if(totalPositions > 0)
        {
         CloseAllPositions();
         ResetCycleReference();
        }
      return true;
     }

   return false;
  }

bool ManageRiskProtections()
  {
   int totalPositions = CountOurPositions();
   double cycleFloating = GetOpenProfit();
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);

   if((balance - g_dayStartBalance) + cycleFloating <= -InpDailyLossUSD)
     {
      g_dailyLossReached = true;
      if(totalPositions > 0)
        {
         CloseAllPositions();
         ResetCycleReference();
        }
      return true;
     }

   if(totalPositions <= 0)
      return false;

   if(InpCloseAllIfEquityBelowBalance)
     {
      if(equity < (balance - InpEquityBufferUSD))
        {
         CloseAllPositions();
         ResetCycleReference();
         return true;
        }
     }

   if(InpCloseAllIfCycleDrawdownUSDExceeded)
     {
      if(cycleFloating <= -InpMaxCycleDrawdownUSD)
        {
         CloseAllPositions();
         ResetCycleReference();
         return true;
        }
     }

   return false;
  }

void ApplyBreakEven()
  {
   if(!InpUseBreakEven)
      return;

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;

      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);

      if(type == POSITION_TYPE_BUY)
        {
         double profitPoints = (bid - openPrice) / _Point;
         if(profitPoints >= InpBETriggerPoints)
           {
            double beSL = NormalizeDouble(openPrice + InpBELockPoints * _Point, digits);
            if(sl < beSL)
               trade.PositionModify(ticket, beSL, tp);
           }
        }
      else if(type == POSITION_TYPE_SELL)
        {
         double profitPoints = (openPrice - ask) / _Point;
         if(profitPoints >= InpBETriggerPoints)
           {
            double beSL = NormalizeDouble(openPrice - InpBELockPoints * _Point, digits);
            if(sl == 0.0 || sl > beSL)
               trade.PositionModify(ticket, beSL, tp);
           }
        }
     }
  }

void ApplyTrailingStops()
  {
   if(!InpUseTrailing)
      return;

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;

      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;

      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);

      if(type == POSITION_TYPE_BUY)
        {
         double profitPoints = (bid - openPrice) / _Point;
         if(profitPoints >= InpTrailStartPoints)
           {
            double newSL = NormalizeDouble(bid - InpTrailStepPoints * _Point, digits);
            if(sl == 0.0 || newSL > sl)
               trade.PositionModify(ticket, newSL, tp);
           }
        }
      else if(type == POSITION_TYPE_SELL)
        {
         double profitPoints = (openPrice - ask) / _Point;
         if(profitPoints >= InpTrailStartPoints)
           {
            double newSL = NormalizeDouble(ask + InpTrailStepPoints * _Point, digits);
            if(sl == 0.0 || newSL < sl)
               trade.PositionModify(ticket, newSL, tp);
           }
        }
     }
  }

int CountOurPositions()
  {
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
         count++;
     }
   return count;
  }

double GetOpenProfit()
  {
   double profit = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
        {
         profit += PositionGetDouble(POSITION_PROFIT);
         profit += PositionGetDouble(POSITION_SWAP);
        }
     }
   return profit;
  }

double GetLastPositionOpenPrice()
  {
   datetime latestTime = 0;
   double lastPrice = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;

      datetime posTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(posTime >= latestTime)
        {
         latestTime = posTime;
         lastPrice  = PositionGetDouble(POSITION_PRICE_OPEN);
        }
     }
   return lastPrice;
  }

double CalculateLotSize(int recoveryIndex)
  {
   double lot = InpLots;

   if(!InpUseFixedLot)
     {
      double balance = AccountInfoDouble(ACCOUNT_BALANCE);
      double riskMoney = balance * InpRiskPercent / 100.0;
      double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double pointValuePerLot = 0.0;

      if(tickSize > 0.0)
         pointValuePerLot = tickValue * (_Point / tickSize);

      if(pointValuePerLot > 0.0 && InpSL > 0)
         lot = riskMoney / (InpSL * pointValuePerLot);
     }

   if(recoveryIndex > 0)
      lot *= MathPow(InpRecoveryMultiplier, recoveryIndex);

   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(InpMaxLot > 0.0)
      maxLot = MathMin(maxLot, InpMaxLot);

   lot = MathMax(lot, minLot);
   lot = MathMin(lot, maxLot);
   lot = NormalizeVolume(lot, lotStep);

   return lot;
  }

double NormalizeVolume(double volume, double step)
  {
   if(step <= 0.0)
      return volume;
   return MathFloor(volume / step) * step;
  }

void CloseAllPositions()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;

      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
         trade.PositionClose(ticket);
     }
  }

string BuildStatusText(string state)
  {
   double balance     = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity      = AccountInfoDouble(ACCOUNT_EQUITY);
   double cycleProfit = GetOpenProfit();
   double dailyProfit = (balance - g_dayStartBalance) + cycleProfit;
   int positions      = CountOurPositions();
   string currency    = AccountInfoString(ACCOUNT_CURRENCY);

   string dirText = (g_cycleDirection > 0 ? "BUY" : (g_cycleDirection < 0 ? "SELL" : "TIDAK ADA"));

   string txt = "";
   txt += "=== XAUUSD M1 Scalper & Recovery (HFM Cent) ===\n";
   txt += "Simbol & Akun  : " + _Symbol + " (" + currency + ")\n";
   txt += "Status         : " + state + "\n";
   txt += "Jumlah Posisi  : " + IntegerToString(positions) + " / " + IntegerToString(InpMaxPositions) + "\n";
   txt += "Profit Siklus  : " + DoubleToString(cycleProfit, 2) + " " + currency + " (Target: " + DoubleToString(InpCycleProfitUSD, 2) + ")\n";
   txt += "Profit Harian  : " + DoubleToString(dailyProfit, 2) + " " + currency + " (Target: " + DoubleToString(InpDailyProfitUSD, 2) + ")\n";
   txt += "Saldo / Ekuitas: " + DoubleToString(balance, 2) + " / " + DoubleToString(equity, 2) + " " + currency + "\n";
   txt += "Arah Siklus    : " + dirText + "\n";
   return txt;
  }
//+------------------------------------------------------------------+
