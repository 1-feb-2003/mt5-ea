//+------------------------------------------------------------------+
//| Algo Strategy Lab — XAUUSD M1 Basket Recovery EA                |
//+------------------------------------------------------------------+
#property strict
#property description "XAUUSD M1 basket recovery scalper with EMA/RSI/ATR filters, cycle profit target and daily target."

#include <Trade\Trade.mqh>
CTrade trade;

input double InpLots                     = 0.01;
input int    InpMagic                    = 900003;
input int    InpSL                       = 200;
input int    InpTP                       = 400;

input ENUM_TIMEFRAMES InpSignalTF        = PERIOD_M1;
input int    InpFastEMA                  = 20;
input int    InpSlowEMA                  = 50;
input int    InpRSIPeriod                = 7;
input double InpRSIBuyLevel              = 55.0;
input double InpRSISellLevel             = 45.0;
input int    InpATRPeriod                = 14;
input double InpMinATRPoints             = 80.0;
input double InpMaxATRPoints             = 800.0;

input bool   InpUseFixedLot              = true;
input double InpRiskPercent              = 1.0;
input double InpMaxLot                   = 1.00;

input double InpCycleProfitUSD           = 2.0;
input double InpDailyProfitUSD           = 20.0;
input bool   InpStopAfterDailyTarget     = false;
input double InpDailyLossUSD             = 30.0;

input int    InpMaxPositions             = 5;
input int    InpRecoveryStepPoints       = 300;
input double InpRecoveryMultiplier       = 1.60;
input bool   InpAllowBuy                 = true;
input bool   InpAllowSell                = true;
input bool   InpOneDirectionPerCycle     = true;
input int    InpCooldownSeconds          = 10;
input int    InpMaxSpreadPoints          = 80;

input bool   InpUseTrailing              = true;
input int    InpTrailStartPoints         = 150;
input int    InpTrailStepPoints          = 80;

input bool   InpCloseAllIfEquityBelowBalance = false;
input double InpEquityBufferUSD          = 0.0;
input bool   InpCloseAllIfCycleDrawdownUSDExceeded = true;
input double InpMaxCycleDrawdownUSD      = 25.0;

int      g_handleFastEMA = INVALID_HANDLE;
int      g_handleSlowEMA = INVALID_HANDLE;
int      g_handleRSI     = INVALID_HANDLE;
int      g_handleATR     = INVALID_HANDLE;

datetime g_lastBarTime   = 0;
datetime g_lastEntryTime = 0;
datetime g_dayStartTime  = 0;
double   g_dayStartBalance = 0.0;
double   g_cycleStartBalance = 0.0;
bool     g_dailyTargetReached = false;
int      g_cycleDirection = 0; // 1 buy, -1 sell, 0 none

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(20);

   g_handleFastEMA = iMA(_Symbol, InpSignalTF, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
   g_handleSlowEMA = iMA(_Symbol, InpSignalTF, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
   g_handleRSI     = iRSI(_Symbol, InpSignalTF, InpRSIPeriod, PRICE_CLOSE);
   g_handleATR     = iATR(_Symbol, InpSignalTF, InpATRPeriod);

   if(g_handleFastEMA == INVALID_HANDLE ||
      g_handleSlowEMA == INVALID_HANDLE ||
      g_handleRSI     == INVALID_HANDLE ||
      g_handleATR     == INVALID_HANDLE)
     {
      Print("Erro ao criar handles dos indicadores.");
      return(INIT_FAILED);
     }

   ResetDailyReference();
   ResetCycleReference();
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_handleFastEMA != INVALID_HANDLE) IndicatorRelease(g_handleFastEMA);
   if(g_handleSlowEMA != INVALID_HANDLE) IndicatorRelease(g_handleSlowEMA);
   if(g_handleRSI     != INVALID_HANDLE) IndicatorRelease(g_handleRSI);
   if(g_handleATR     != INVALID_HANDLE) IndicatorRelease(g_handleATR);
  }

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
  {
   if(_Symbol != "XAUUSD" && StringFind(_Symbol, "XAUUSD") < 0)
     {
      Comment("EA projetado para XAUUSD. Simbolo atual: ", _Symbol);
     }

   CheckNewDay();
   ManageCycleTargets();
   ManageRiskProtections();
   ApplyTrailingStops();

   if(g_dailyTargetReached && InpStopAfterDailyTarget)
     {
      Comment(BuildStatusText("Meta diaria atingida; aguardando proximo dia."));
      return;
     }

   if(!IsNewBar())
     {
      Comment(BuildStatusText("Aguardando novo candle."));
      return;
     }

   if(!CanTradeNow())
     {
      Comment(BuildStatusText("Filtros bloquearam nova entrada."));
      return;
     }

   int signal = GetSignal();
   if(signal == 0)
     {
      Comment(BuildStatusText("Sem sinal valido."));
      return;
     }

   int totalPositions = CountOurPositions();
   if(totalPositions == 0)
     {
      OpenInitialPosition(signal);
      Comment(BuildStatusText("Tentativa de entrada inicial."));
      return;
     }

   if(totalPositions < InpMaxPositions)
     {
      TryRecoveryEntry();
     }

   Comment(BuildStatusText("Gerenciando cesta."));
  }

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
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

   if(g_dayStartTime == 0 || nowStruct.day != dayStruct.day || nowStruct.mon != dayStruct.mon || nowStruct.year != dayStruct.year)
     {
      ResetDailyReference();
      g_dailyTargetReached = false;
     }
  }

void ResetDailyReference()
  {
   g_dayStartTime = TimeCurrent();
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
  }

void ResetCycleReference()
  {
   g_cycleStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_cycleDirection = 0;
  }

bool CanTradeNow()
  {
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
      return false;
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
      return false;
   if(AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) == 0)
      return false;

   int spreadPoints = (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(spreadPoints > InpMaxSpreadPoints)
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
      return false;

   return true;
  }

int GetSignal()
  {
   double fast[3], slow[3], rsi[3], atr[3];
   ArraySetAsSeries(fast, true);
   ArraySetAsSeries(slow, true);
   ArraySetAsSeries(rsi, true);
   ArraySetAsSeries(atr, true);

   if(CopyBuffer(g_handleFastEMA, 0, 0, 3, fast) < 3) return 0;
   if(CopyBuffer(g_handleSlowEMA, 0, 0, 3, slow) < 3) return 0;
   if(CopyBuffer(g_handleRSI,     0, 0, 3, rsi)  < 3) return 0;
   if(CopyBuffer(g_handleATR,     0, 0, 3, atr)  < 3) return 0;

   double atrPoints = atr[1] / _Point;
   if(atrPoints < InpMinATRPoints || atrPoints > InpMaxATRPoints)
      return 0;

   bool upTrend   = fast[1] > slow[1] && fast[2] <= slow[2] ? true : (fast[1] > slow[1]);
   bool downTrend = fast[1] < slow[1] && fast[2] >= slow[2] ? true : (fast[1] < slow[1]);

   if(InpAllowBuy && upTrend && rsi[1] >= InpRSIBuyLevel)
      return 1;

   if(InpAllowSell && downTrend && rsi[1] <= InpRSISellLevel)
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
      if(trade.Buy(lot, _Symbol, 0.0, sl, tp, "CycleStartBuy"))
        {
         g_lastEntryTime = TimeCurrent();
         g_cycleDirection = 1;
         ResetCycleReference();
         g_cycleDirection = 1;
        }
     }
   else if(direction < 0)
     {
      if(InpSL > 0) sl = NormalizeDouble(bid + InpSL * _Point, digits);
      if(InpTP > 0) tp = NormalizeDouble(bid - InpTP * _Point, digits);
      if(trade.Sell(lot, _Symbol, 0.0, sl, tp, "CycleStartSell"))
        {
         g_lastEntryTime = TimeCurrent();
         g_cycleDirection = -1;
         ResetCycleReference();
         g_cycleDirection = -1;
        }
     }
  }

void TryRecoveryEntry()
  {
   if(g_cycleDirection == 0)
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

   if(adverseDistancePoints < InpRecoveryStepPoints)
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
      if(trade.Buy(lot, _Symbol, 0.0, sl, tp, "RecoveryBuy"))
         g_lastEntryTime = TimeCurrent();
     }
   else
     {
      if(InpSL > 0) sl = NormalizeDouble(bid + InpSL * _Point, digits);
      if(InpTP > 0) tp = NormalizeDouble(bid - InpTP * _Point, digits);
      if(trade.Sell(lot, _Symbol, 0.0, sl, tp, "RecoverySell"))
         g_lastEntryTime = TimeCurrent();
     }
  }

void ManageCycleTargets()
  {
   int totalPositions = CountOurPositions();
   double openProfit = GetOpenProfit();
   double dailyProfit = AccountInfoDouble(ACCOUNT_BALANCE) - g_dayStartBalance;

   if(totalPositions > 0 && openProfit >= InpCycleProfitUSD)
     {
      CloseAllPositions();
      ResetCycleReference();
      return;
     }

   if(dailyProfit >= InpDailyProfitUSD)
     {
      g_dailyTargetReached = true;
      if(totalPositions > 0)
        {
         CloseAllPositions();
         ResetCycleReference();
        }
     }
  }

void ManageRiskProtections()
  {
   int totalPositions = CountOurPositions();
   if(totalPositions <= 0)
      return;

   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   double cycleFloating = GetOpenProfit();

   if(InpCloseAllIfEquityBelowBalance)
     {
      if(equity < (balance - InpEquityBufferUSD))
        {
         CloseAllPositions();
         ResetCycleReference();
         return;
        }
     }

   if(InpCloseAllIfCycleDrawdownUSDExceeded)
     {
      if(cycleFloating <= -InpMaxCycleDrawdownUSD)
        {
         CloseAllPositions();
         ResetCycleReference();
         return;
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
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;

      string symbol = PositionGetString(POSITION_SYMBOL);
      long magic = PositionGetInteger(POSITION_MAGIC);
      if(symbol != _Symbol || magic != InpMagic) continue;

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
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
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
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
         profit += PositionGetDouble(POSITION_PROFIT);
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
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;

      datetime posTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(posTime >= latestTime)
        {
         latestTime = posTime;
         lastPrice = PositionGetDouble(POSITION_PRICE_OPEN);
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
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;

      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
         trade.PositionClose(ticket);
     }
  }

string BuildStatusText(string state)
  {
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   double dailyProfit = balance - g_dayStartBalance;
   double cycleProfit = GetOpenProfit();
   int positions = CountOurPositions();

   string txt;
   txt = "XAUUSD M1 Basket EA\n";
   txt += "Estado: " + state + "\n";
   txt += "Posicoes: " + IntegerToString(positions) + "\n";
   txt += "Lucro ciclo aberto: " + DoubleToString(cycleProfit, 2) + " USD\n";
   txt += "Lucro diario: " + DoubleToString(dailyProfit, 2) + " USD\n";
   txt += "Balance: " + DoubleToString(balance, 2) + " | Equity: " + DoubleToString(equity, 2) + "\n";
   txt += "Direcao ciclo: " + (g_cycleDirection > 0 ? "BUY" : (g_cycleDirection < 0 ? "SELL" : "NONE"));
   return txt;
  }
