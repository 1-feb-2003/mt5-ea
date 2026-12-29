//+------------------------------------------------------------------+
//|                                           RobotV10_XAUUSD_M1.mq5 |
//|        EA "Robot V10" - XAUUSD M1 - dari video akun TikTok       |
//|        "Cara Robot Versi 10 Bekerja"                             |
//+------------------------------------------------------------------+
//  ALUR SESUAI VIDEO:
//  1. INITIAL - Robot memindai price action. Saat emas konsolidasi
//     (contoh: Konsolidasi @ 2650.00), robot memasang jebakan 2 arah
//     otomatis: Buy Stop 2652.00 dan Sell Stop 2648.00 (lot 0.10).
//  2. SKENARIO 1 (Breakout) - Harga breakout naik: Buy Stop tereksekusi,
//     Sell Stop dihapus. Order berjalan ke TP +$35.00 (lot 0.10).
//     (Berlaku juga arah sebaliknya bila Sell Stop yang tereksekusi.)
//  3. SKENARIO 2 (Balik arah) - Harga berbalik: floating order breakout
//     menyentuh -$12.00. Robot mengunci dengan hedging: buka order lawan
//     0.20 lot (2x lot dasar) di pasar. Zona dikunci dari harga entry
//     breakout sampai harga hedge.
//  4. PEMBAGIAN HEDGE 0.20 LOT - 0.10 lot "Tahan Minus Awal" (menahan
//     minus order breakout, tanpa TP) + 0.10 lot "Kejar Profit" yang
//     mengikuti turunnya harga dengan TP +$62.00 (= minus awal $12 +
//     profit bersih $50). Saat TP itu kena, seluruh basket ditutup:
//     PROFIT BERSIH +$50.00.
//
//  Catatan: video hanya menampilkan angka-angka di atas. Aturan yang
//  tidak dijelaskan di video (definisi konsolidasi, masa berlaku order,
//  batas zona) dibuat sebagai input dengan nilai awal yang wajar.
//  EA ini butuh akun MT5 mode HEDGING (bisa lebih dari 1 posisi searah).
//
//  LOT & AKUN CENT:
//  Lot dasar 0.01 -> hedge 2x = 0.02 lot (0.01 tahan + 0.01 kejar).
//  Semua target uang di input ditulis dalam DOLAR dan otomatis diskalakan
//  sesuai lot. Untuk lot 0.01 nilainya 1/10 dari video (0.10 lot):
//  TP breakout $3.50, trigger hedge $1.20, profit bersih $5.00.
//  Bila EA mendeteksi akun CENT, nilai dolar itu dikali 100 ke sen
//  (contoh: $3.50 -> 350 sen). Tidak perlu diubah manual.
//+------------------------------------------------------------------+
#property copyright "Robot V10"
#property version   "1.10"
#property description "Robot V10 - jebakan 2 arah saat konsolidasi, TP breakout, hedge 2x lot, tutup basket di profit bersih (XAUUSD M1, lot dasar 0.01, hedge 0.02, cocok akun cent)"

#include <Trade\Trade.mqh>

//--- Input ---------------------------------------------------------
input group "=== Umum ==="
input long   InpMagic             = 100010; // Magic number
input int    InpSlippagePoints    = 30;     // Slippage / deviation (points)
input int    InpMaxSpreadPoints   = 60;     // Spread maksimum saat scan (points), 0 = tanpa batas

input group "=== 1. Initial: pindai konsolidasi & jebakan 2 arah ==="
input int    InpConsolBars        = 8;      // Jumlah candle M1 untuk deteksi konsolidasi
input int    InpMaxRangePoints    = 300;    // Lebar maksimum konsolidasi (points)
input int    InpTrapOffsetPoints  = 200;    // Jarak Buy Stop / Sell Stop dari harga tengah (points)
input double InpBaseLot           = 0.01;   // Lot dasar (Buy Stop = Sell Stop = 0.01)
input int    InpTrapExpiryMinutes = 60;     // Jebakan kedaluwarsa bila tak tersentuh (menit)
input int    InpCooldownBars      = 3;      // Jeda (candle) setelah basket selesai sebelum scan lagi

input group "=== 2. Skenario 1: Breakout kejar profit ==="
input double InpBreakoutTPMoney   = 3.50;   // TP order breakout (dolar; 1/10 dari video $35 krn lot 0.01)

input group "=== 3-4. Skenario 2: Hedging Fixed Zone ==="
input double InpHedgeTriggerMoney = 1.20;   // Floating minus yang memicu hedge (dolar; 1/10 dari video $12)
input double InpHedgeMultiplier   = 2.0;    // Pengali lot hedge (2.0 = 0.02 lot)
input double InpNetProfitMoney    = 5.00;   // Target PROFIT BERSIH basket (dolar; 1/10 dari video $50)
input bool   InpCloseAtZoneTop    = true;   // Tutup basket bila harga balik ke harga entry breakout (batas zona)

//--- Peran order dibedakan lewat magic number (aman saat EA restart)
#define  ROLE_BRK    1
#define  ROLE_HOLD   2
#define  ROLE_CHASE  3
#define  ROLE_TRAP   4

CTrade   trade;
double   g_valuePerPricePerLot = 0.0;  // uang (mata uang akun) per 1.0 gerak harga per 1.0 lot
double   g_moneyScale = 1.0;           // 1 = akun biasa (USD), 100 = akun cent (input dolar -> sen)
datetime g_lastBar    = 0;
datetime g_cooldownTo = 0;

//+------------------------------------------------------------------+
//| Helper                                                           |
//+------------------------------------------------------------------+
ulong MagicOf(int role) { return (ulong)InpMagic + (ulong)role; }

double NormalizePrice(double p) { return NormalizeDouble(p, _Digits); }

double NormalizeLot(double lot)
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double mn   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step > 0.0) lot = MathFloor(lot / step + 0.0000001) * step;
   lot = MathMax(mn, MathMin(mx, lot));
   return NormalizeDouble(lot, 2);
}

// Uang per 1.0 perubahan harga, untuk 1.0 lot
double CalcValuePerPricePerLot()
{
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_PROFIT);
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return tv / ts;
}

// Jarak harga untuk mencapai sejumlah uang pada lot tertentu
double MoneyToPrice(double money, double lots)
{
   if(g_valuePerPricePerLot <= 0.0 || lots <= 0.0) return 0.0;
   return money / (g_valuePerPricePerLot * lots);
}

// Akun cent: mata uang akun berakhiran 'c' (USDc, USC, EURc) atau memuat "cent"
bool IsCentAccount()
{
   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   StringToLower(cur);
   if(StringFind(cur, "cent") >= 0) return true;
   int len = StringLen(cur);
   if(len >= 3 && StringSubstr(cur, len - 1, 1) == "c") return true;
   return false;
}

// Target uang dari input (dolar) -> satuan uang akun (sen bila akun cent)
double MoneyTarget(double inpDollars) { return inpDollars * g_moneyScale; }

double BreakoutTPTarget()  { return MoneyTarget(InpBreakoutTPMoney); }
double HedgeTriggerTarget() { return MoneyTarget(InpHedgeTriggerMoney); }
double NetProfitTarget()   { return MoneyTarget(InpNetProfitMoney); }

bool HedgingAccount()
{
   return ((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
}

int SpreadPoints()
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(_Point <= 0.0) return 0;
   return (int)MathRound((ask - bid) / _Point);
}

ulong FindPos(int role)
{
   ulong magic = MagicOf(role);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != magic) continue;
      return ticket;
   }
   return 0;
}

bool HasTrap()
{
   ulong magic = MagicOf(ROLE_TRAP);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) == magic) return true;
   }
   return false;
}

void DeleteTraps()
{
   ulong magic = MagicOf(ROLE_TRAP);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != magic) continue;
      if(!trade.OrderDelete(ticket))
         Print("Robot V10: gagal hapus pending #", ticket, " rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
   }
}

void RemoveExpiredTraps()
{
   if(InpTrapExpiryMinutes <= 0) return;
   long life = (long)InpTrapExpiryMinutes * 60;
   ulong magic = MagicOf(ROLE_TRAP);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != magic) continue;
      datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      if(TimeCurrent() - setup >= life)
      {
         if(trade.OrderDelete(ticket))
            Print("Robot V10: jebakan kedaluwarsa, pending #", ticket, " dihapus");
      }
   }
}

bool IsNewBar()
{
   datetime t = iTime(_Symbol, _Period, 0);
   if(t == 0) return false;
   if(t == g_lastBar) return false;
   g_lastBar = t;
   return true;
}

void StartCooldown()
{
   g_cooldownTo = TimeCurrent() + (datetime)InpCooldownBars * PeriodSeconds(_Period);
}

//+------------------------------------------------------------------+
//| Tutup semua posisi basket + pending jebakan                      |
//+------------------------------------------------------------------+
void CloseBasket()
{
   int roles[3] = { ROLE_BRK, ROLE_HOLD, ROLE_CHASE };
   for(int r = 0; r < 3; r++)
   {
      ulong magic = MagicOf(roles[r]);
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != magic) continue;
         trade.SetExpertMagicNumber(magic);
         if(!trade.PositionClose(ticket))
            Print("Robot V10: gagal tutup posisi #", ticket, " rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
      }
   }
   DeleteTraps();
}

//+------------------------------------------------------------------+
//| Skenario 3: buka hedge lawan arah, dibagi 2 (tahan + kejar)      |
//+------------------------------------------------------------------+
void OpenHedge(long brkType, double brkOpen, double brkLots, double initialLoss)
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   double baseLot  = NormalizeLot(InpBaseLot);
   double totalLot = NormalizeLot(baseLot * MathMax(InpHedgeMultiplier, 2.0));
   double holdLot  = baseLot;                    // 0.10 lot : tahan minus awal
   double chaseLot = NormalizeLot(totalLot - holdLot); // 0.10 lot : kejar profit
   if(chaseLot <= 0.0)
   {
      Print("Robot V10: lot hedge terlalu kecil untuk dibagi (perbesar InpHedgeMultiplier).");
      return;
   }

   // TP setengah "kejar profit" = minus awal yang dikunci + target profit bersih
   // contoh video: 12 + 50 = $62 untuk 0.10 lot -> harga bergerak 6.20
   double chaseMoney = initialLoss + NetProfitTarget();
   double chaseDist  = MoneyToPrice(chaseMoney, chaseLot);
   if(chaseDist <= 0.0) return;

   if(brkType == POSITION_TYPE_BUY)
   {
      // BUY breakout minus -> hedge SELL
      trade.SetExpertMagicNumber(MagicOf(ROLE_HOLD));
      if(!trade.Sell(holdLot, _Symbol, 0.0, 0.0, 0.0, "V10-HOLD"))
      {
         Print("Robot V10: gagal buka SELL tahan rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
         return;
      }
      trade.SetExpertMagicNumber(MagicOf(ROLE_CHASE));
      double tp = NormalizePrice(bid - chaseDist);
      if(!trade.Sell(chaseLot, _Symbol, 0.0, 0.0, tp, "V10-CHASE"))
      {
         Print("Robot V10: gagal buka SELL kejar rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
         // batalkan setengah tahan agar state tetap bersih -> dicoba lagi tick berikutnya
         ulong h = FindPos(ROLE_HOLD);
         if(h != 0) { trade.SetExpertMagicNumber(MagicOf(ROLE_HOLD)); trade.PositionClose(h); }
         return;
      }
   }
   else
   {
      // SELL breakout minus -> hedge BUY
      trade.SetExpertMagicNumber(MagicOf(ROLE_HOLD));
      if(!trade.Buy(holdLot, _Symbol, 0.0, 0.0, 0.0, "V10-HOLD"))
      {
         Print("Robot V10: gagal buka BUY tahan rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
         return;
      }
      trade.SetExpertMagicNumber(MagicOf(ROLE_CHASE));
      double tp = NormalizePrice(ask + chaseDist);
      if(!trade.Buy(chaseLot, _Symbol, 0.0, 0.0, tp, "V10-CHASE"))
      {
         Print("Robot V10: gagal buka BUY kejar rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
         ulong h = FindPos(ROLE_HOLD);
         if(h != 0) { trade.SetExpertMagicNumber(MagicOf(ROLE_HOLD)); trade.PositionClose(h); }
         return;
      }
   }

   PrintFormat("Robot V10: HEDGE aktif. Minus awal $%.2f | hedge %.2f lot (tahan %.2f + kejar %.2f) | TP kejar $%.2f | entry breakout %.2f",
               initialLoss, holdLot + chaseLot, holdLot, chaseLot, chaseMoney, brkOpen);
}

//+------------------------------------------------------------------+
//| Kelola posisi breakout yang sedang berjalan                      |
//+------------------------------------------------------------------+
void ManageBreakout(ulong brk, ulong hold, ulong chase)
{
   if(!PositionSelectByTicket(brk)) return;
   long   type   = PositionGetInteger(POSITION_TYPE);
   double open   = PositionGetDouble(POSITION_PRICE_OPEN);
   double lots   = PositionGetDouble(POSITION_VOLUME);
   double profit = PositionGetDouble(POSITION_PROFIT);
   double bid    = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask    = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   if(hold == 0 && chase == 0)
   {
      // Skenario 1 / 3: breakout berjalan, belum di-hedge
      if(profit <= -HedgeTriggerTarget())
         OpenHedge(type, open, lots, -profit);
      return;
   }

   // Skenario 4: hedge aktif. Bila setengah "kejar profit" sudah kena TP
   // (posisi chase hilang), tutup sisa basket -> profit bersih terkunci.
   if(chase == 0)
   {
      Print("Robot V10: TP setengah 'kejar profit' kena -> tutup basket (profit bersih).");
      CloseBasket();
      StartCooldown();
      return;
   }

   // Pengaman batas zona: harga balik ke harga entry breakout
   if(InpCloseAtZoneTop)
   {
      if(type == POSITION_TYPE_BUY && bid >= open)
      {
         Print("Robot V10: harga balik ke batas atas zona -> tutup basket.");
         CloseBasket();
         StartCooldown();
         return;
      }
      if(type == POSITION_TYPE_SELL && ask <= open)
      {
         Print("Robot V10: harga balik ke batas bawah zona -> tutup basket.");
         CloseBasket();
         StartCooldown();
         return;
      }
   }
}

//+------------------------------------------------------------------+
//| Skenario 1: pindai konsolidasi lalu pasang jebakan 2 arah        |
//+------------------------------------------------------------------+
void ScanAndTrap()
{
   int n = MathMax(2, InpConsolBars);
   double hh = 0.0, ll = 0.0;
   for(int i = 1; i <= n; i++)
   {
      double h = iHigh(_Symbol, _Period, i);
      double l = iLow(_Symbol, _Period, i);
      if(h <= 0.0 || l <= 0.0) return;
      if(i == 1) { hh = h; ll = l; }
      else       { hh = MathMax(hh, h); ll = MathMin(ll, l); }
   }

   double rangePoints = (hh - ll) / _Point;
   if(rangePoints > InpMaxRangePoints) return; // belum konsolidasi

   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   long   stops = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = (double)stops * _Point;

   double mid = (hh + ll) / 2.0;
   double off = (double)InpTrapOffsetPoints * _Point;
   double buyStop  = NormalizePrice(mid + off);
   double sellStop = NormalizePrice(mid - off);

   // Order stop harus berada di luar harga sekarang (sesuai jarak minimum broker)
   if(buyStop  < ask + minDist) return;
   if(sellStop > bid - minDist) return;

   double lot  = NormalizeLot(InpBaseLot);
   double tpDist = MoneyToPrice(BreakoutTPTarget(), lot);
   if(tpDist <= 0.0) return;
   if(tpDist < minDist) tpDist = minDist;
   double tpBuy  = NormalizePrice(buyStop + tpDist);
   double tpSell = NormalizePrice(sellStop - tpDist);

   trade.SetExpertMagicNumber(MagicOf(ROLE_TRAP));
   bool okBuy = trade.BuyStop(lot, buyStop, _Symbol, 0.0, tpBuy, ORDER_TIME_GTC, 0, "V10-TRAP");
   if(!okBuy)
      Print("Robot V10: gagal pasang Buy Stop rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());

   bool okSell = trade.SellStop(lot, sellStop, _Symbol, 0.0, tpSell, ORDER_TIME_GTC, 0, "V10-TRAP");
   if(!okSell)
      Print("Robot V10: gagal pasang Sell Stop rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());

   if(okBuy && okSell)
      PrintFormat("Robot V10: JEBAKAN 2 ARAH | konsolidasi %.2f-%.2f (tengah %.2f) | Buy Stop %.2f TP %.2f | Sell Stop %.2f TP %.2f | lot %.2f",
                  ll, hh, mid, buyStop, tpBuy, sellStop, tpSell, lot);
   else
      DeleteTraps(); // jangan tinggalkan satu kaki jebakan
}

//+------------------------------------------------------------------+
//| Event handlers                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints((ulong)InpSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.LogLevel(LOG_LEVEL_ERRORS);

   g_valuePerPricePerLot = CalcValuePerPricePerLot();
   if(g_valuePerPricePerLot <= 0.0)
   {
      Print("Robot V10: nilai tick simbol tidak terbaca. EA dihentikan.");
      return(INIT_FAILED);
   }
   g_moneyScale = IsCentAccount() ? 100.0 : 1.0;
   if(!HedgingAccount())
      Print("Robot V10: PERINGATAN - akun bukan mode HEDGING. Hedge 0.02 lot tidak bisa jalan. Gunakan akun hedging MT5.");
   string acctNote = (g_moneyScale > 1.0) ? "CENT: input dolar x100" : "biasa";
   PrintFormat("Robot V10 siap di %s %s | akun %s (%s) | uang per 1.0 harga per 1.0 lot = %.2f | lot dasar %.2f | hedge %.2f lot | TP breakout %.2f | trigger hedge %.2f | profit bersih %.2f (semua dalam mata uang akun)",
               _Symbol, EnumToString(_Period), AccountInfoString(ACCOUNT_CURRENCY), acctNote,
               g_valuePerPricePerLot, NormalizeLot(InpBaseLot), NormalizeLot(InpBaseLot) * MathMax(InpHedgeMultiplier, 2.0),
               BreakoutTPTarget(), HedgeTriggerTarget(), NetProfitTarget());
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   Comment("");
}

void OnTick()
{
   if(!HedgingAccount())
   {
      Comment("Robot V10: butuh akun HEDGING");
      return;
   }

   ulong brk   = FindPos(ROLE_BRK);
   ulong hold  = FindPos(ROLE_HOLD);
   ulong chase = FindPos(ROLE_CHASE);

   //--- Ada posisi basket (breakout / hedge) -> kelola
   if(brk != 0 || hold != 0 || chase != 0)
   {
      DeleteTraps(); // OCO: kaki jebakan yang tidak tereksekusi dihapus

      if(brk != 0)
      {
         ManageBreakout(brk, hold, chase);
         if(FindPos(ROLE_BRK) != 0)
            Comment("Robot V10: ", (hold == 0 && chase == 0) ? "BREAKOUT AKTIF - kejar profit $" : "HEDGE AKTIF - basket menuju profit bersih $",
                    DoubleToString((hold == 0 && chase == 0) ? BreakoutTPTarget() : NetProfitTarget(), 2));
      }
      else
      {
         // Posisi breakout hilang (TP/SL) tetapi hedge masih ada -> tutup sisa basket
         CloseBasket();
         StartCooldown();
      }
      return;
   }

   //--- Tidak ada posisi: siapkan jebakan baru
   RemoveExpiredTraps();
   if(HasTrap())
   {
      Comment("Robot V10: MENUNGGU JEBAKAN 2 ARAH TERSENTUH");
      return;
   }
   if(!IsNewBar()) return;
   if(TimeCurrent() < g_cooldownTo)
   {
      Comment("Robot V10: JEDA SETELAH BASKET SELESAI");
      return;
   }
   if(InpMaxSpreadPoints > 0 && SpreadPoints() > InpMaxSpreadPoints) return;

   ScanAndTrap();

   if(HasTrap())
      Comment("Robot V10: JEBAKAN 2 ARAH TERPASANG (Buy Stop + Sell Stop)");
   else
      Comment("Robot V10: SCANNING PRICE ACTION");
}
//+------------------------------------------------------------------+
