//+------------------------------------------------------------------+
//|                                            ALPER_PRO_v2_13.mq5   |
//|  Panel dashboard + auto trade untuk MetaTrader 5                 |
//|  Tampilan panel mengikuti screenshot ALPER PRO v2.13             |
//+------------------------------------------------------------------+
#property copyright "ALPER PRO v2.13"
#property version   "2.13"
#property description "ALPER PRO v2.13 - dashboard panel dan auto trade"

#include <Trade\Trade.mqh>

//--- mode kerja EA (ditampilkan di panel POSITION)
enum ENUM_ALPER_MODE
{
   ALPER_WAITING_ENTRY = 0,   // WAITING ENTRY
   ALPER_AUTO          = 1    // AUTO TRADE
};

//--- input identitas panel
input int               InpMagic           = 12345;              // Magic number (terlihat di Scope)
input ENUM_ALPER_MODE   InpMode            = ALPER_AUTO;         // Mode trading (AUTO = aktif entry)
input string            InpMoneyLabel      = "USC (CENT)";       // Label uang di Scope
input string            InpLicenseName     = "MAGIUS";           // Nama lisensi (footer)
input string            InpLicenseStatus   = "ACTIVE";           // Status lisensi (footer)
input string            InpAccountStatus   = "EXPIRY";           // Status akun (footer)
input double            InpInitialUSD      = 100.0;              // Modal awal (USD)
input double            InpRateIDR         = 17604.0;            // Kurs USD ke IDR

//--- input panel
input int               InpPanelX          = 10;                 // Posisi panel X (pixel)
input int               InpPanelY          = 10;                 // Posisi panel Y (pixel)
input int               InpPanelW          = 700;                // Lebar panel (pixel)

//--- input auto trade
input double            InpLot             = 0.01;               // Lot awal
input double            InpLotMult         = 1.0;                // Pengali lot per layer
input int               InpMaxLayers       = 50;                 // Maksimal layer
input double            InpTpBasketUSD     = 0.01;               // TP basket (USD)
input double            InpBasketSLUSD     = 0.0;                // SL basket (USD, 0 = OFF)
input int               InpLayerStepPoints = 200;                // Jarak layer (point)
input ENUM_TIMEFRAMES   InpSignalTF        = PERIOD_M15;         // Timeframe sinyal
input int               InpEmaFast         = 20;                 // EMA cepat
input int               InpEmaSlow         = 50;                 // EMA lambat
input bool              InpNewsFilter      = false;              // Filter berita (ON/OFF)
input int               InpNewsMinutes     = 30;                 // Menit blokir sekitar berita
input bool              InpSessionFilter   = false;              // Filter jam sesi (ON/OFF)
input int               InpSessStartGMT    = 0;                  // Jam mulai sesi (GMT)
input int               InpSessEndGMT      = 23;                 // Jam selesai sesi (GMT)
input double            InpDDWarnPct       = 10.0;               // DD (%) status WARNING
input double            InpDDDangerPct     = 20.0;               // DD (%) status DANGER

//--- prefix object panel di chart
#define PFX          "ALPER_"

//--- warna panel
#define CLR_TITLEBG  C'10,22,38'
#define CLR_BG       C'16,34,54'
#define CLR_HDR      C'22,70,106'
#define CLR_BRD      C'40,92,134'
#define CLR_HEAD     C'41,182,246'
#define CLR_LBL      C'138,162,186'
#define CLR_TXT      C'235,242,250'
#define CLR_GREEN    C'0,230,118'
#define CLR_RED      C'255,82,82'
#define CLR_GOLD     C'255,193,7'
#define CLR_FOOT     C'0,230,118'

//--- variabel global
CTrade   trade;
int      gX = 10;
int      gY = 10;
int      gW = 700;
double   gPeak = 0.0;        // puncak equity (USC)
double   gMaxDD = 0.0;       // max drawdown tercatat (USC)
double   gMaxDDPct = 0.0;    // max drawdown tercatat (%)
int      gHf = INVALID_HANDLE;
int      gHs = INVALID_HANDLE;
datetime gLastBar = 0;

//+------------------------------------------------------------------+
//| Fungsi format angka gaya Indonesia: 13.474,00                    |
//+------------------------------------------------------------------+
string Fmt(double v,int dec)
{
   bool neg=(v<0);
   if(neg) v=-v;
   string s=DoubleToString(v,dec);
   int p=StringFind(s,".");
   string ip=(p<0)?s:StringSubstr(s,0,p);
   string fp=(p<0)?"":StringSubstr(s,p+1);
   string out="";
   int n=StringLen(ip);
   for(int i=0;i<n;i++)
   {
      out+=StringSubstr(ip,i,1);
      int rem=n-1-i;
      if(rem>0 && rem%3==0) out+=".";
   }
   if(dec>0) out+=","+fp;
   if(neg) out="-"+out;
   return out;
}

//+------------------------------------------------------------------+
//| Konversi mata uang akun ke USC (cent)                            |
//+------------------------------------------------------------------+
double AcctToUSC(double v)
{
   string cur=AccountInfoString(ACCOUNT_CURRENCY);
   if(StringFind(cur,"USC")>=0) return v;
   if(cur=="USD") return v*100.0;
   return v;
}

double UsdToUSC(double usd)
{
   return usd*100.0;
}

double UsdToAcct(double usd)
{
   string cur=AccountInfoString(ACCOUNT_CURRENCY);
   if(StringFind(cur,"USC")>=0) return usd*100.0;
   if(cur=="USD") return usd;
   return usd;
}

string ShortCur()
{
   int sp=StringFind(InpMoneyLabel," ");
   if(sp>0) return StringSubstr(InpMoneyLabel,0,sp);
   return InpMoneyLabel;
}

// "212,00 USC ($2.12) / Rp37.320"
string MoneyFull(double usc)
{
   double usd=usc/100.0;
   return Fmt(usc,2)+" "+ShortCur()+" ($"+Fmt(usd,2)+") / Rp"+Fmt(usd*InpRateIDR,0);
}

// "13.474,00 USC ($134.74)"
string MoneyShort(double usc)
{
   double usd=usc/100.0;
   return Fmt(usc,2)+" "+ShortCur()+" ($"+Fmt(usd,2)+")";
}

color SgnColor(double v)
{
   if(v<-0.0000001) return CLR_RED;
   return CLR_GREEN;
}

//+------------------------------------------------------------------+
//| Gambar kotak panel                                               |
//+------------------------------------------------------------------+
void ObjRect(string name,int x,int y,int w,int h,color bg,color brd)
{
   name=PFX+name;
   if(ObjectFind(0,name)<0)
   {
      ObjectCreate(0,name,OBJ_RECTANGLE_LABEL,0,0,0);
      ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,name,OBJPROP_BORDER_TYPE,BORDER_FLAT);
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,name,OBJPROP_BACK,false);
      ObjectSetInteger(0,name,OBJPROP_ZORDER,0);
   }
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,name,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,name,OBJPROP_COLOR,brd);
}

//+------------------------------------------------------------------+
//| Gambar teks panel                                                |
//+------------------------------------------------------------------+
void ObjText(string name,string txt,int x,int y,color clr,int sz)
{
   name=PFX+name;
   if(ObjectFind(0,name)<0)
   {
      ObjectCreate(0,name,OBJ_LABEL,0,0,0);
      ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,name,OBJPROP_ANCHOR,ANCHOR_LEFT_UPPER);
      ObjectSetString(0,name,OBJPROP_FONT,"Consolas");
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,name,OBJPROP_BACK,false);
      ObjectSetInteger(0,name,OBJPROP_ZORDER,1);
   }
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,sz);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetString(0,name,OBJPROP_TEXT,txt);
}

//+------------------------------------------------------------------+
//| Baris label + value dalam satu kolom                             |
//+------------------------------------------------------------------+
void LV(string key,int x,int y,string label,string value,color vclr,int labelW)
{
   ObjText(key+"_l",label,x,y,CLR_LBL,8);
   ObjText(key+"_v",value,x+labelW,y,vclr,8);
}

//+------------------------------------------------------------------+
//| Band judul seksi + badan seksi                                   |
//+------------------------------------------------------------------+
void Band(string key,int y,int bodyH,string title)
{
   ObjRect(key+"_h",gX,y,gW,22,CLR_HDR,CLR_BRD);
   ObjText(key+"_ht",title,gX+10,y+4,CLR_HEAD,9);
   ObjRect(key+"_b",gX,y+22,gW,bodyH,CLR_BG,CLR_BRD);
}

//+------------------------------------------------------------------+
//| Tanggal awal hari (00:00:00)                                     |
//+------------------------------------------------------------------+
datetime DayStart(datetime t)
{
   MqlDateTime dt;
   TimeToStruct(t,dt);
   dt.hour=0;
   dt.min=0;
   dt.sec=0;
   return StructToTime(dt);
}

//+------------------------------------------------------------------+
//| Jumlah profit realized pada rentang tanggal (USC)                |
//+------------------------------------------------------------------+
double RangeProfitUSC(datetime from,datetime to)
{
   if(!HistorySelect(from,to)) return 0.0;
   int n=HistoryDealsTotal();
   double sum=0.0;
   for(int i=0;i<n;i++)
   {
      ulong tk=HistoryDealGetTicket(i);
      if(tk==0) continue;
      if((long)HistoryDealGetInteger(tk,DEAL_MAGIC)!=InpMagic) continue;
      if(HistoryDealGetString(tk,DEAL_SYMBOL)!=_Symbol) continue;
      if((long)HistoryDealGetInteger(tk,DEAL_TYPE)==DEAL_TYPE_BALANCE) continue;
      sum+=HistoryDealGetDouble(tk,DEAL_PROFIT)
          +HistoryDealGetDouble(tk,DEAL_COMMISSION)
          +HistoryDealGetDouble(tk,DEAL_SWAP);
   }
   return AcctToUSC(sum);
}

//+------------------------------------------------------------------+
//| Total deposit dan withdrawal pada rentang tanggal (USC)          |
//+------------------------------------------------------------------+
void RangeCashflow(datetime from,datetime to,double &depo,double &wd)
{
   depo=0.0;
   wd=0.0;
   if(!HistorySelect(from,to)) return;
   int n=HistoryDealsTotal();
   for(int i=0;i<n;i++)
   {
      ulong tk=HistoryDealGetTicket(i);
      if(tk==0) continue;
      if((long)HistoryDealGetInteger(tk,DEAL_TYPE)!=DEAL_TYPE_BALANCE) continue;
      double p=HistoryDealGetDouble(tk,DEAL_PROFIT);
      if(p>=0) depo+=AcctToUSC(p);
      else wd+=AcctToUSC(-p);
   }
}

//+------------------------------------------------------------------+
//| Ringkasan posisi EA pada simbol ini                              |
//+------------------------------------------------------------------+
void PosSummary(int &buys,int &sells,double &buyLots,double &sellLots,double &floatingAcct)
{
   buys=0;
   sells=0;
   buyLots=0.0;
   sellLots=0.0;
   floatingAcct=0.0;
   for(int i=0;i<PositionsTotal();i++)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      long type=PositionGetInteger(POSITION_TYPE);
      double vol=PositionGetDouble(POSITION_VOLUME);
      floatingAcct+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      if(type==POSITION_TYPE_BUY)
      {
         buys++;
         buyLots+=vol;
      }
      else
      {
         sells++;
         sellLots+=vol;
      }
   }
}

//+------------------------------------------------------------------+
//| Simpan / muat state drawdown (agar tidak reset saat restart)     |
//+------------------------------------------------------------------+
string StateName(string suffix)
{
   return "ALPER_"+IntegerToString(InpMagic)+"_"+_Symbol+"_"+suffix;
}

void SaveState()
{
   GlobalVariableSet(StateName("PEAK"),gPeak);
   GlobalVariableSet(StateName("MAXDD"),gMaxDD);
   GlobalVariableSet(StateName("MAXDDPCT"),gMaxDDPct);
}

void LoadState()
{
   gPeak=GlobalVariableCheck(StateName("PEAK"))?GlobalVariableGet(StateName("PEAK")):0.0;
   gMaxDD=GlobalVariableCheck(StateName("MAXDD"))?GlobalVariableGet(StateName("MAXDD")):0.0;
   gMaxDDPct=GlobalVariableCheck(StateName("MAXDDPCT"))?GlobalVariableGet(StateName("MAXDDPCT")):0.0;
   if(gPeak<=0) gPeak=AcctToUSC(AccountInfoDouble(ACCOUNT_EQUITY));
}

void UpdatePeakDD()
{
   double eq=AcctToUSC(AccountInfoDouble(ACCOUNT_EQUITY));
   if(eq>gPeak) gPeak=eq;
   if(gPeak>0)
   {
      double dd=gPeak-eq;
      if(dd>gMaxDD)
      {
         gMaxDD=dd;
         gMaxDDPct=dd/gPeak*100.0;
      }
   }
   SaveState();
}

//+------------------------------------------------------------------+
//| Status risiko                                                    |
//+------------------------------------------------------------------+
string RiskText(double ddPct,color &clr)
{
   clr=CLR_GREEN;
   if(ddPct>=InpDDDangerPct)
   {
      clr=CLR_RED;
      return "DANGER";
   }
   if(ddPct>=InpDDWarnPct)
   {
      clr=CLR_GOLD;
      return "WARNING";
   }
   return "SAFE";
}

//+------------------------------------------------------------------+
//| Jam GMT sekarang (fraksi jam)                                    |
//+------------------------------------------------------------------+
double GmtHourNow()
{
   datetime srv=TimeTradeServer();
   long diff=(long)srv-(long)TimeGMT();
   double offH=MathRound((diff/3600.0)*4.0)/4.0;
   MqlDateTime st;
   TimeToStruct(srv,st);
   double h=st.hour+st.min/60.0-offH;
   while(h<0) h+=24.0;
   while(h>=24.0) h-=24.0;
   return h;
}

//+------------------------------------------------------------------+
//| Teks Market Session di panel                                     |
//+------------------------------------------------------------------+
string SessionText()
{
   datetime srv=TimeTradeServer();
   long diff=(long)srv-(long)TimeGMT();
   double offH=MathRound((diff/3600.0)*4.0)/4.0;
   MqlDateTime st;
   TimeToStruct(srv,st);
   double gmtH=st.hour+st.min/60.0-offH;
   while(gmtH<0) gmtH+=24.0;
   while(gmtH>=24.0) gmtH-=24.0;
   string sess;
   if(st.day_of_week==0 || st.day_of_week==6) sess="MARKET CLOSED";
   else if(gmtH<8) sess="ASIA/TOKYO";
   else if(gmtH<13) sess="LONDON";
   else if(gmtH<17) sess="LONDON/NEW YORK";
   else if(gmtH<22) sess="NEW YORK";
   else sess="SYDNEY";
   string sgn=(offH>=0)?"+":"-";
   string offTxt=StringFormat("GMT%s%.2f",sgn,MathAbs(offH));
   return sess+" | Server "+TimeToString(srv,TIME_MINUTES)+" "+offTxt+" | Jadwal 24/5";
}

//+------------------------------------------------------------------+
//| Gambar ulang seluruh isi panel                                   |
//+------------------------------------------------------------------+
void RefreshPanel()
{
   //==== data ====
   double balance=AcctToUSC(AccountInfoDouble(ACCOUNT_BALANCE));
   double equity =AcctToUSC(AccountInfoDouble(ACCOUNT_EQUITY));
   double freeMgn=AcctToUSC(AccountInfoDouble(ACCOUNT_MARGIN_FREE));
   double mlevel =AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   long   lev    =AccountInfoInteger(ACCOUNT_LEVERAGE);

   int buys=0,sells=0;
   double buyLots=0.0,sellLots=0.0,floatingAcct=0.0;
   PosSummary(buys,sells,buyLots,sellLots,floatingAcct);
   double floating=AcctToUSC(floatingAcct);
   int layers=buys+sells;

   datetime now=TimeCurrent();
   datetime todayStart=DayStart(now);
   double realizedToday=RangeProfitUSC(todayStart,todayStart+86400);
   double yesterdayP=RangeProfitUSC(todayStart-86400,todayStart-1);
   double netToday=realizedToday+floating;

   double curDD=(gPeak>equity)?gPeak-equity:0.0;
   double curDDPct=(gPeak>0)?curDD/gPeak*100.0:0.0;

   MqlDateTime dt;
   TimeToStruct(now,dt);
   int sinceMon=(dt.day_of_week==0)?6:dt.day_of_week-1;
   datetime weekStart=todayStart-sinceMon*86400;
   double weekP=RangeProfitUSC(weekStart,todayStart+86400);
   double lastWeekP=RangeProfitUSC(weekStart-7*86400,weekStart-1);

   double depo=0.0,wd=0.0;
   RangeCashflow(0,now+86400,depo,wd);
   double modal=UsdToUSC(InpInitialUSD);
   if(depo<=0.0 && wd<=0.0) depo=modal;
   double profitEA=balance-depo+wd;

   //==== layout ====
   int x=gX;
   int y=gY;
   int xL=gX+12;
   int xC=gX+168;
   int xR=gX+350;

   //--- judul
   ObjRect("ttl_bg",x,y,gW,46,CLR_TITLEBG,CLR_BRD);
   ObjText("ttl_t","ALPER PRO v2.13",x+10,y+5,CLR_GOLD,12);
   ObjText("ttl_v","v2.13",x+gW-80,y+9,CLR_LBL,8);
   ObjText("ttl_s","Scope "+_Symbol+" + MAGIC | Money: "+InpMoneyLabel+" | "+_Symbol+" #"+IntegerToString(InpMagic),x+10,y+26,CLR_LBL,8);
   y+=46+6;

   //--- ACCOUNT
   Band("acc",y,46,"ACCOUNT");
   int by=y+22;
   ObjText("acc_l1","Balance",xL,by+4,CLR_LBL,8);
   ObjText("acc_l2","Equity",xR,by+4,CLR_LBL,8);
   ObjText("acc_v1",MoneyFull(balance),xL,by+22,CLR_TXT,8);
   ObjText("acc_v2",MoneyFull(equity),xR,by+22,CLR_TXT,8);
   y+=22+46+6;

   //--- TODAY PERFORMANCE
   Band("tdy",y,84,"TODAY PERFORMANCE");
   by=y+22;
   ObjText("tdy_l1","Realized Today",xL,by+4,CLR_LBL,7);
   ObjText("tdy_v1",MoneyFull(realizedToday),xL,by+16,SgnColor(realizedToday),11);
   LV("tdy_fl",xL,by+44,"Floating",MoneyFull(floating),SgnColor(floating),90);
   LV("tdy_nt",xL,by+62,"Net Today",MoneyFull(netToday),SgnColor(netToday),90);
   LV("tdy_dd",xR,by+6,"Current DD",MoneyFull(curDD)+" ("+Fmt(curDDPct,2)+"%)",CLR_GREEN,100);
   LV("tdy_md",xR,by+23,"Max DD Record",MoneyFull(gMaxDD)+" ("+Fmt(gMaxDDPct,2)+"%)",CLR_GREEN,100);
   LV("tdy_yd",xR,by+40,"Yesterday",MoneyFull(yesterdayP),SgnColor(yesterdayP),100);
   color rclr;
   string rtxt=RiskText(curDDPct,rclr);
   LV("tdy_rs",xR,by+57,"Risk Status",rtxt,rclr,100);
   y+=22+84+6;

   //--- REKAP 7 HARI
   Band("rkp",y,132,"REKAP 7 HARI");
   by=y+22;
   for(int i=0;i<7;i++)
   {
      datetime d=todayStart-i*86400;
      double p=RangeProfitUSC(d,d+86400);
      string nm;
      if(i==0) nm="hari ini";
      else if(i==1) nm="kemarin";
      else nm="-"+IntegerToString(i)+" hari";
      int ry=by+5+i*17;
      ObjText("rk_n"+IntegerToString(i),nm,xL,ry,CLR_LBL,8);
      ObjText("rk_d"+IntegerToString(i),TimeToString(d,TIME_DATE),xL+58,ry,CLR_LBL,8);
      ObjText("rk_p"+IntegerToString(i),"P "+MoneyFull(p),xL+126,ry,SgnColor(p),8);
   }
   LV("rk_w1",xR,by+5,"Minggu ini",MoneyFull(weekP),SgnColor(weekP),92);
   LV("rk_w2",xR,by+22,"Minggu lalu",MoneyFull(lastWeekP),SgnColor(lastWeekP),92);
   ObjText("rk_cf","ACCOUNT CASHFLOW",xR,by+45,CLR_TXT,8);
   LV("rk_c1",xR,by+62,"Modal awal",MoneyFull(modal),CLR_TXT,92);
   LV("rk_c2",xR,by+79,"Total depo",MoneyFull(depo),CLR_TXT,92);
   LV("rk_c3",xR,by+96,"Withdrawal",MoneyFull(wd),CLR_TXT,92);
   LV("rk_c4",xR,by+113,"Profit EA",MoneyFull(profitEA),CLR_TXT,92);
   y+=22+132+6;

   //--- POSITION, EXPOSURE & MARGIN
   Band("pos",y,78,"POSITION, EXPOSURE & MARGIN");
   by=y+22;
   LV("ps_buy",xL,by+5,"BUY",IntegerToString(buys)+" posisi / "+Fmt(buyLots,2)+" lot",CLR_TXT,50);
   LV("ps_sel",xL,by+22,"SELL",IntegerToString(sells)+" posisi / "+Fmt(sellLots,2)+" lot",CLR_TXT,50);
   LV("ps_lay",xL,by+39,"Layer",IntegerToString(layers)+" / "+IntegerToString(InpMaxLayers),CLR_TXT,50);
   string modeTxt="WAITING ENTRY";
   if(InpMode==ALPER_AUTO && layers>0) modeTxt="AUTO TRADE";
   LV("ps_mod",xC,by+5,"Mode",modeTxt,CLR_TXT,84);
   LV("ps_tp",xC,by+22,"TP Basket",MoneyShort(UsdToUSC(InpTpBasketUSD)),CLR_TXT,84);
   LV("ps_nf",xC,by+39,"News Filter",InpNewsFilter?"ON":"OFF",CLR_TXT,84);
   LV("ps_fm",xR,by+5,"Free Margin",MoneyShort(freeMgn),CLR_TXT,95);
   LV("ps_ml",xR,by+22,"Margin Level",Fmt(mlevel,2)+"%",CLR_GREEN,95);
   LV("ps_lv",xR,by+39,"Leverage","1:"+IntegerToString(lev),CLR_TXT,95);
   ObjText("ps_ms","Market Session: "+SessionText(),xL,by+56,CLR_LBL,8);
   y+=22+78+6;

   //--- footer status
   ObjRect("ftr_bg",x,y,gW,24,CLR_TITLEBG,CLR_BRD);
   ObjText("ftr_t",InpLicenseName+": ACTIVE | LICENSE: "+InpLicenseStatus+" | ACCOUNT: "+InpAccountStatus,x+10,y+5,CLR_FOOT,8);

   ChartRedraw();
}

//+------------------------------------------------------------------+
//| Normalisasi volume lot                                           |
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
{
   double mn=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double mx=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double st=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(st<=0) st=0.01;
   lot=MathFloor(lot/st)*st;
   if(lot<mn) lot=mn;
   if(lot>mx) lot=mx;
   return NormalizeDouble(lot,2);
}

//+------------------------------------------------------------------+
//| Sinyal entry: arah tren EMA cepat vs EMA lambat (bar tertutup)  |
//+------------------------------------------------------------------+
int Signal()
{
   if(gHf==INVALID_HANDLE || gHs==INVALID_HANDLE) return 0;
   double f[1],s[1];
   if(CopyBuffer(gHf,0,1,1,f)<1) return 0;
   if(CopyBuffer(gHs,0,1,1,s)<1) return 0;
   if(f[0]>s[0]) return 1;
   if(f[0]<s[0]) return -1;
   return 0;
}

//+------------------------------------------------------------------+
//| Tutup semua posisi EA pada simbol ini                            |
//+------------------------------------------------------------------+
void CloseAll()
{
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      trade.PositionClose(tk);
   }
}

//+------------------------------------------------------------------+
//| Tambah layer bila harga bergerak melawan arah posisi             |
//+------------------------------------------------------------------+
void TryLayer(int dir)
{
   int buys=0,sells=0;
   double bl=0.0,sl=0.0,fl=0.0;
   PosSummary(buys,sells,bl,sl,fl);
   int count=(dir==0)?buys:sells;
   if(count<=0 || count>=InpMaxLayers) return;

   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double ext=0.0;
   for(int i=0;i<PositionsTotal();i++)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      long t=PositionGetInteger(POSITION_TYPE);
      double op=PositionGetDouble(POSITION_PRICE_OPEN);
      if(dir==0 && t==POSITION_TYPE_BUY)
      {
         if(ext==0.0 || op<ext) ext=op;
      }
      if(dir==1 && t==POSITION_TYPE_SELL)
      {
         if(ext==0.0 || op>ext) ext=op;
      }
   }
   if(ext<=0.0) return;

   double step=InpLayerStepPoints*_Point;
   double lot=NormalizeLot(InpLot*MathPow(InpLotMult,count));
   string cmt="ALPER L"+IntegerToString(count+1);
   if(dir==0 && ask<=ext-step) trade.Buy(lot,_Symbol,0,0,0,cmt);
   if(dir==1 && bid>=ext+step) trade.Sell(lot,_Symbol,0,0,0,cmt);
}

//+------------------------------------------------------------------+
//| Filter jam sesi                                                  |
//+------------------------------------------------------------------+
bool SessionOK()
{
   if(!InpSessionFilter) return true;
   MqlDateTime g;
   TimeToStruct(TimeGMT(),g);
   if(g.day_of_week==0 || g.day_of_week==6) return false;
   double h=GmtHourNow();
   if(InpSessStartGMT<=InpSessEndGMT) return (h>=InpSessStartGMT && h<InpSessEndGMT);
   return (h>=InpSessStartGMT || h<InpSessEndGMT);
}

//+------------------------------------------------------------------+
//| Filter berita (kalender ekonomi MT5)                             |
//+------------------------------------------------------------------+
string SymbolBaseCurrency()
{
   if(StringLen(_Symbol)>=6) return StringSubstr(_Symbol,3,3);
   return "USD";
}

bool NewsBlocked()
{
   if(!InpNewsFilter) return false;
   datetime now=TimeTradeServer();
   MqlCalendarValue vals[];
   int n=CalendarValueHistory(vals,now-InpNewsMinutes*60,now+InpNewsMinutes*60,NULL,SymbolBaseCurrency());
   if(n<=0) return false;
   for(int i=0;i<n;i++)
   {
      MqlCalendarEvent ev;
      if(!CalendarEventById(vals[i].event_id,ev)) continue;
      if(ev.importance!=CALENDAR_IMPORTANCE_HIGH) continue;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Mesin auto trade                                                 |
//+------------------------------------------------------------------+
void Manage()
{
   int buys=0,sells=0;
   double bl=0.0,sl=0.0,fl=0.0;
   PosSummary(buys,sells,bl,sl,fl);
   int total=buys+sells;

   //--- TP basket
   double tpTarget=UsdToAcct(InpTpBasketUSD);
   if(total>0 && fl>=tpTarget)
   {
      CloseAll();
      gLastBar=0;   // boleh entry lagi di tick berikutnya
      return;
   }
   //--- SL basket (opsional)
   if(total>0 && InpBasketSLUSD>0 && fl<=-UsdToAcct(InpBasketSLUSD))
   {
      CloseAll();
      gLastBar=0;
      return;
   }

   //--- blokir entry baru saat DD bahaya
   double eqUSC=AcctToUSC(AccountInfoDouble(ACCOUNT_EQUITY));
   double ddPct=(gPeak>0)?(gPeak-eqUSC)/gPeak*100.0:0.0;
   if(ddPct>=InpDDDangerPct) return;

   if(!SessionOK()) return;
   if(NewsBlocked()) return;

   datetime bt=iTime(_Symbol,InpSignalTF,0);
   bool newBar=(bt!=gLastBar && bt>0);
   if(newBar) gLastBar=bt;

   //--- belum ada posisi: cari sinyal di bar baru
   if(total==0)
   {
      if(!newBar) return;
      int sig=Signal();
      if(sig>0) trade.Buy(NormalizeLot(InpLot),_Symbol,0,0,0,"ALPER");
      else if(sig<0) trade.Sell(NormalizeLot(InpLot),_Symbol,0,0,0,"ALPER");
      return;
   }

   //--- sudah ada posisi: tambah layer searah
   if(buys>0 && sells==0) TryLayer(0);
   else if(sells>0 && buys==0) TryLayer(1);
}

//+------------------------------------------------------------------+
//| Event handler                                                    |
//+------------------------------------------------------------------+
int OnInit()
{
   gX=InpPanelX;
   gY=InpPanelY;
   gW=InpPanelW;

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(30);
   trade.SetTypeFillingBySymbol(_Symbol);

   gHf=iMA(_Symbol,InpSignalTF,InpEmaFast,0,MODE_EMA,PRICE_CLOSE);
   gHs=iMA(_Symbol,InpSignalTF,InpEmaSlow,0,MODE_EMA,PRICE_CLOSE);

   ObjectsDeleteAll(0,PFX);
   LoadState();
   EventSetTimer(1);
   RefreshPanel();
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   SaveState();
   if(gHf!=INVALID_HANDLE) IndicatorRelease(gHf);
   if(gHs!=INVALID_HANDLE) IndicatorRelease(gHs);
   ObjectsDeleteAll(0,PFX);
   ChartRedraw();
}

void OnTick()
{
   UpdatePeakDD();
   if(InpMode==ALPER_AUTO) Manage();
}

void OnTimer()
{
   UpdatePeakDD();
   RefreshPanel();
}
//+------------------------------------------------------------------+
