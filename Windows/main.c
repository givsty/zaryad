#undef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#include <winsock2.h>
#include <windows.h>
#include <bluetoothapis.h>
#include <shellapi.h>
#include <setupapi.h>
#include <hidsdi.h>
#include <initguid.h>
#include <devpkey.h>
#include <stdio.h>
#include <wchar.h>
#include "protocol.h"
#include "font.h"
#define N 64
#define TRAY (WM_APP+10)
#define DONE (WM_APP+11)
#define KEY L"Software\\ZaryadTray"
#define RUN L"Software\\Microsoft\\Windows\\CurrentVersion\\Run"
#define APP L"Заряд"
typedef struct {WCHAR name[160],id[260],detail[180];int p,charge,est,latched,connected;} Device;
typedef struct {Device d[N];int n;} List;
static List data,next;
static HWND win;
static NOTIFYICONDATAW ni;
static int busy,started,alerts,limit,radio,settings,scroll,expanded=-1,height,manual,active,login,focused;
static UINT recreate;
static HFONT normal;
static WCHAR stamp[64];
static const DEVPROPKEY battery={{0x104ea319,0x6ee2,0x4701,{0xbd,0x47,0x8d,0xdb,0xf4,0x25,0xbb,0xe5}},2};
static int get(LPCWSTR k,int def){
 DWORD x=0,n=4;return RegGetValueW(HKEY_CURRENT_USER,KEY,k,RRF_RT_REG_DWORD,NULL,&x,&n)?def:(int)x;
}
static void save(LPCWSTR k,int val){RegSetKeyValueW(HKEY_CURRENT_USER,KEY,k,REG_DWORD,&val,4);}
static void startLogin(void){
 WCHAR path[1024]={L'"'};DWORD n=GetModuleFileNameW(NULL,path+1,1000);
 if(!n||n>=1000)return;
 wcscpy(path+n+1,L"\" --tray");
 LONG err=login?RegDeleteKeyValueW(HKEY_CURRENT_USER,RUN,L"Zaryad"):RegSetKeyValueW(HKEY_CURRENT_USER,RUN,L"Zaryad",REG_SZ,path,(DWORD)(wcslen(path)+1)*2);
 if(!err)login=!login;else MessageBoxW(win,L"Не удалось изменить автозапуск.",APP,MB_ICONWARNING);
}
static Device* entry(const WCHAR*key,const WCHAR*name){
 for(int i=0;i<next.n;i++)if(!_wcsicmp(next.d[i].id,key))return next.d+i;
 if(next.n>=N)return NULL;
 Device*d=next.d+next.n++;d->p=-1;lstrcpynW(d->id,key,260);lstrcpynW(d->name,name,160);return d;
}
static void scanBT(void){
 HDEVINFO h=SetupDiGetClassDevsW(NULL,NULL,NULL,DIGCF_ALLCLASSES|DIGCF_PRESENT);
 if(h==INVALID_HANDLE_VALUE)return;
 SP_DEVINFO_DATA info={sizeof(info)};
 for(int i=0;SetupDiEnumDeviceInfo(h,i,&info);i++){
  WCHAR id[512],key[260],name[256]={0};
  if(!SetupDiGetDeviceInstanceIdW(h,&info,id,512,NULL))continue;
  if(_wcsnicmp(id,L"BTHENUM\\",8)&&_wcsnicmp(id,L"BTHLE\\",6)&&_wcsnicmp(id,L"BTHLEDEVICE\\",12))continue;
  DEVPROPTYPE t;DWORD size=0;U p=255;DEVPROP_BOOLEAN on=0;
  BOOL known=SetupDiGetDevicePropertyW(h,&info,&DEVPKEY_DeviceContainer_IsConnected,&t,(PBYTE)&on,1,NULL,0)&&t==DEVPROP_TYPE_BOOLEAN;
  if(known&&!on)continue;
  if(!SetupDiGetDevicePropertyW(h,&info,&battery,&t,&p,1,&size,0)||t!=DEVPROP_TYPE_BYTE||p>100)p=255;
  BOOL parent=(!_wcsnicmp(id,L"BTHENUM\\DEV_",12)||!_wcsnicmp(id,L"BTHLE\\DEV_",10));
  if(!parent&&p>100)continue;
  if(!known&&parent){
   const WCHAR*addr=wcschr(id,L'_');
   if(addr){
    BLUETOOTH_DEVICE_INFO dev={sizeof(dev)};
    dev.Address.ullLong=wcstoull(addr+1,NULL,16);
    if(dev.Address.ullLong&&BluetoothGetDeviceInfo(NULL,&dev)==ERROR_SUCCESS){
     if(!dev.fConnected)continue;
     known=TRUE;
    }
   }
  }
  GUID g={0};
  if(SetupDiGetDevicePropertyW(h,&info,&DEVPKEY_Device_ContainerId,&t,(PBYTE)&g,sizeof(g),NULL,0)&&g.Data1)
    swprintf(key,260,L"%08x-%04x-%04x-%016llx",(unsigned)g.Data1,g.Data2,g.Data3,*(unsigned long long*)g.Data4);
  else lstrcpynW(key,id,260);
  if(!SetupDiGetDeviceRegistryPropertyW(h,&info,SPDRP_FRIENDLYNAME,NULL,(PBYTE)name,sizeof(name),NULL))
    SetupDiGetDeviceRegistryPropertyW(h,&info,SPDRP_DEVICEDESC,NULL,(PBYTE)name,sizeof(name),NULL);
  Device*d=entry(key,*name?name:L"Устройство Bluetooth");if(!d)break;
  if(parent&&*name)lstrcpynW(d->name,name,160);
  if(p<=100)d->p=p;
  d->connected|=known;
  wcscpy(d->detail,d->connected?L"Bluetooth · Подключено":L"Bluetooth · Последние данные Windows");
 }
 SetupDiDestroyDeviceInfoList(h);
 int keep=0;for(int i=0;i<next.n;i++)if(next.d[i].connected||next.d[i].p>=0)next.d[keep++]=next.d[i];next.n=keep;
}
// Shared vendor collections only. All I/O is on the scan worker.
static int transfer(HANDLE h,U*b,int n,int write,int ms){
 OVERLAPPED o={0};o.hEvent=CreateEventW(NULL,TRUE,FALSE,NULL);if(!o.hEvent)return 0;
 DWORD got=0;BOOL ok=write?WriteFile(h,b,n,&got,&o):ReadFile(h,b,n,&got,&o);
 if(!ok&&GetLastError()==ERROR_IO_PENDING){
  if(WaitForSingleObject(o.hEvent,ms)!=WAIT_OBJECT_0)CancelIoEx(h,&o);
  ok=GetOverlappedResult(h,&o,&got,TRUE);
 }
 CloseHandle(o.hEvent);return ok?(int)got:0;
}
static int frame(HANDLE h,U op,const U*body,int n,int ms){
 U a[65]={0,op,(U)n};memcpy(a+5,body,n);int crc=crc16(a+1,64);a[3]=crc;a[4]=crc>>8;
 if(transfer(h,a,65,1,400)!=65)return -2;
 ULONGLONG until=GetTickCount64()+ms;
 while(1){
  int left=(int)(until-GetTickCount64());if(left<=0)break;
  int len=transfer(h,a,65,0,left);if(!len)break;
  int p=headsetLevel(a,len);if(p>=0)return p;
 }
 return -1;
}
static int g435(HANDLE h){
 const U init[]={80,65,6,1,13,0,37,52,18,90,90,1,0,0,0,240,0,0,0};
 U one=1,two=2;int val=-1;
 if(frame(h,132,&one,1,60)==-2||frame(h,133,&one,1,60)==-2)return -1;
 if(frame(h,128,init,19,460)!=-2&&frame(h,128,(U[]){80,65,14,2,1,224},6,125)!=-2&&
    frame(h,128,(U[]){80,65,14,3,2,225,1},7,125)!=-2&&frame(h,128,(U[]){80,65,14,4,1,224},6,125)!=-2)
  val=frame(h,128,(U[]){80,65,6,5,1,0,49},7,350);
 frame(h,133,&two,1,60);return val<0?-1:val;
}
// G435 revision 046D:0ACB uses a feature-report bridge. It can briefly interrupt audio,
// so it is only entered from an explicitly requested manual scan (see README).
static int classicBridge(HANDLE h,U op,const U*body,int n){
 U b[515];ZeroMemory(b,sizeof(b));b[0]=6;b[1]=op;b[2]=3;
 if(n<0||n>512)return 0;if(n)memcpy(b+3,body,n);
 if(transfer(h,b,sizeof(b),1,900)!=sizeof(b))return 0;
 ULONGLONG until=GetTickCount64()+700;
 while(GetTickCount64()<until){
  U ack[8];int left=(int)(until-GetTickCount64());if(left<=0)break;
  int got=transfer(h,ack,8,0,left);if(got<=0)break;
  if(got>=2&&ack[0]==6&&(ack[1]==0x5a||ack[1]==0xfe))return 1;
 }
 return 0;
}
static int classicFeature(HANDLE h,U*r){
 U b[64];ZeroMemory(b,sizeof(b));b[0]=6;
 if(!HidD_GetFeature(h,b,64))return 0;
 memcpy(r,b,64);return 1;
}
enum {REQ_ANY,REQ_STATUS,REQ_BATTERY};
static int classicMatch(const U*r,int mode,U seq){
 static const U status[]={2,0,0xe3};
 if(mode==REQ_STATUS)return hasBytes(r,64,status,3);
 if(mode==REQ_BATTERY){U tag[]={7,0,6,(U)(seq|0x80)};return hasBytes(r,64,tag,4);}
 return 1;
}
static int classicRequest(HANDLE h,const U*body,int n,int mode,U seq,U*out){
 U packet[16];if(n<0||n>12)return 0;packet[0]=(U)n;packet[1]=0;memcpy(packet+2,body,n);
 if(!classicBridge(h,4,packet,n+2))return 0;
 for(int i=0;i<30;i++){
  Sleep(30);U r[64];if(!classicFeature(h,r))return 0;
  if(r[1]==0xff)continue;
  if(classicMatch(r,mode,seq)){if(out)memcpy(out,r,64);return 1;}
 }
 return 0;
}
static int classicBattery(HANDLE h,U seq){
 U ask[]={0x50,0x41,6,seq,1,0,0x31},r[64];
 if(!classicRequest(h,ask,7,REQ_BATTERY,seq,r))return -1;
 return headsetVoltage(r,64);
}
static int g435Classic(HANDLE h){
 static const U status[]={0x50,0x41,14,1,1,0xe3};
 static const U unlock[]={0x50,0x41,14,3,2,0xe1,1};
 static const U ready[]={2,0,0xe3,1};
 int mv=-1;
 if(classicBridge(h,1,NULL,0)){
  U r[64];
  for(int i=0;i<12;i++)if(!classicFeature(h,r)||r[1]==0xff)break;
  if(classicRequest(h,status,6,REQ_STATUS,0,r)&&hasBytes(r,64,ready,4)){
   mv=classicBattery(h,2);
   if(mv<0&&classicRequest(h,unlock,7,REQ_ANY,0,r))mv=classicBattery(h,4);
  }
 }
 for(int i=0;i<2;i++)if(classicBridge(h,8,NULL,0))break;
 return mv;
}
// JM03 receivers expose input, output and feature reports as separate top-level HID
// collections. 25A7:FA7C sends the 17-byte request as a feature report on 0xFF02 and
// delivers the reply on the input-only 0xFF01 collection. Rukh uses an output report.
static int ardorRead(HANDLE out,HANDLE in,int feature,U*reply,int n){
 U req[17]={8,4};req[16]=73;int got=0;
 if(feature){
  if(out==INVALID_HANDLE_VALUE||in==INVALID_HANDLE_VALUE)return 0;
  if(!HidD_SetFeature(out,req,17))return 0;
  got=transfer(in,reply,n,0,800);
 }else{
  if(out==INVALID_HANDLE_VALUE)return 0;
  if(transfer(out,req,17,1,400)==17)got=transfer(out,reply,n,0,600);
 }
 return got;
}
// SONiX 2.4G keyboards (Attack Shark X85 and compatible models). Only the read-only
// battery command is sent, on the 33-byte FF60 vendor collection. The radio may need
// one request to wake, hence two attempts; a zero level means "not available".
static int sonixRead(HANDLE h){
 U req[33],junk[33];sonixQuery(req,33);
 for(int attempt=0;attempt<2;attempt++){
  while(transfer(h,junk,33,0,0)>0){}
  if(transfer(h,req,33,1,500)!=33)continue;
  ULONGLONG until=GetTickCount64()+650;
  while(GetTickCount64()<until){
   int left=(int)(until-GetTickCount64());U reply[33]={0};
   int got=transfer(h,reply,33,0,left);if(got<=0)break;
   int level=sonixLevel(reply,got);if(level>=0)return level;
  }
 }
 return -1;
}
typedef struct {
 unsigned code;
 WCHAR name[160];
 WCHAR input[512],feature[512],output[512],classic[512],modern[512],sonix[512];
} Receiver;
#define MAX_REC 32
static Receiver recs[MAX_REC];
static int recCount;
static int sonixDongle(unsigned code){
 return code==0x0c45fefe||code==0x0c45fdfd||code==0x05ac024f;
}
static int wirelessName(const WCHAR*text){
 if(!text||!*text)return 0;
 WCHAR s[256];lstrcpynW(s,text,256);CharLowerBuffW(s,lstrlenW(s));
 static const WCHAR*keys[]={L"wireless",L"receiver",L"2.4g",L"2,4g",L"lightspeed",L"dongle",L"радиоприём",L"радиоприем",L"беспровод"};
 for(int i=0;i<(int)(sizeof(keys)/sizeof(keys[0]));i++)if(wcsstr(s,keys[i]))return 1;
 return 0;
}
static void trimName(WCHAR*s){
 int n=(int)wcslen(s);while(n&&(s[n-1]==L' '||s[n-1]==L'\t'||s[n-1]==L'\r'||s[n-1]==L'\n'))s[--n]=0;
 WCHAR*a=s;while(*a==L' '||*a==L'\t')a++;if(a!=s)memmove(s,a,((size_t)wcslen(a)+1)*sizeof(WCHAR));
}
static Receiver*receiverFor(unsigned code,const WCHAR*product){
 int classic=code==0x046d0acb,modern=code==0x046d0adf,edge=code==0x25a7fa7c,rukh=code==0x3554f53e;
 int sonix=sonixDongle(code);
 if(!classic&&!modern&&!edge&&!rukh&&!sonix&&!wirelessName(product))return NULL;
 Receiver*r=NULL;for(int i=0;i<recCount;i++)if(recs[i].code==code){r=recs+i;break;}
 if(!r){
  if(recCount>=MAX_REC)return NULL;
  r=recs+recCount++;ZeroMemory(r,sizeof(*r));r->code=code;
  if(classic||modern)wcscpy(r->name,L"Logitech G435");
  else if(edge)wcscpy(r->name,L"ARDOR Edge Air Ultra");
  else if(rukh)wcscpy(r->name,L"ARDOR Rukh");
  else if(code==0x0c45fefe)wcscpy(r->name,L"Attack Shark X85"); // model confirmed by the owner of this PC
  else if(sonix){lstrcpynW(r->name,product,160);trimName(r->name);if(!r->name[0])wcscpy(r->name,L"Клавиатура 2.4G");}
  else{lstrcpynW(r->name,product,160);trimName(r->name);if(!r->name[0])wcscpy(r->name,L"USB-приёмник");}
 }
 return r;
}
static void receivers(void){
 GUID g;HidD_GetHidGuid(&g);
 HDEVINFO h=SetupDiGetClassDevsW(&g,NULL,NULL,DIGCF_DEVICEINTERFACE|DIGCF_PRESENT);
 if(h==INVALID_HANDLE_VALUE)return;
 recCount=0;SP_DEVICE_INTERFACE_DATA face={sizeof(face)};
 for(int i=0;SetupDiEnumDeviceInterfaces(h,NULL,&g,i,&face);i++){
  BYTE buf[4096];PSP_DEVICE_INTERFACE_DETAIL_DATA_W det=(void*)buf;det->cbSize=sizeof(*det);
  if(!SetupDiGetDeviceInterfaceDetailW(h,&face,det,sizeof(buf),NULL,NULL))continue;
  HANDLE f=CreateFileW(det->DevicePath,0,FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,0,NULL);
  if(f==INVALID_HANDLE_VALUE)continue;
  HIDD_ATTRIBUTES attr={sizeof(attr)};HIDP_CAPS caps={0};WCHAR product[160]={0};PHIDP_PREPARSED_DATA prep=NULL;
  BOOL ok=HidD_GetAttributes(f,&attr)&&attr.VendorID;
  if(ok){HidD_GetProductString(f,product,sizeof(product));product[159]=0;trimName(product);}
  if(ok&&HidD_GetPreparsedData(f,&prep)){ok=HidP_GetCaps(prep,&caps);HidD_FreePreparsedData(prep);}else ok=0;
  CloseHandle(f);if(!ok)continue;
  unsigned code=((unsigned)attr.VendorID<<16)|attr.ProductID;
  if(code==0x25a7fa7b||code==0x3554f53d)continue; // wired siblings of the supported receivers
  Receiver*r=receiverFor(code,product);if(!r)continue;
  const WCHAR*path=det->DevicePath;
  int edge=code==0x25a7fa7c,rukh=code==0x3554f53e;
  if(sonixDongle(code)&&caps.UsagePage==0xff60&&caps.Usage==0x61&&caps.InputReportByteLength==33&&caps.OutputReportByteLength==33&&!r->sonix[0])lstrcpynW(r->sonix,path,512);
  if((edge||rukh)&&caps.UsagePage==0xff01&&caps.InputReportByteLength==17&&!r->input[0])lstrcpynW(r->input,path,512);
  if(edge&&caps.UsagePage==0xff02&&caps.FeatureReportByteLength==17&&!r->feature[0])lstrcpynW(r->feature,path,512);
  if(rukh&&caps.UsagePage==0xff01&&caps.OutputReportByteLength==17&&!r->output[0])lstrcpynW(r->output,path,512);
  if(code==0x046d0adf&&caps.UsagePage==0xff00&&caps.InputReportByteLength==65&&caps.OutputReportByteLength==65&&!r->modern[0])lstrcpynW(r->modern,path,512);
  if(code==0x046d0acb&&caps.UsagePage==0xffc0&&caps.InputReportByteLength==8&&caps.OutputReportByteLength==515&&caps.FeatureReportByteLength==64&&!r->classic[0])lstrcpynW(r->classic,path,512);
 }
 SetupDiDestroyDeviceInfoList(h);
 for(int i=0;i<recCount;i++){
  Receiver*r=recs+i;WCHAR key[32];swprintf(key,32,L"%04X:%04X",r->code>>16,r->code&65535);
  Device*d=entry(key,r->name);if(!d)break;
  int classic=r->code==0x046d0acb,modern=r->code==0x046d0adf,edge=r->code==0x25a7fa7c,rukh=r->code==0x3554f53e;
  int headset=classic||modern;int ardor=edge||rukh;
  int sonix=sonixDongle(r->code);
  if(!headset&&!ardor&&!sonix){swprintf(d->detail,180,L"USB %ls · Приёмник найден · заряд недоступен",key);continue;}
  if(sonix){
   swprintf(d->detail,180,L"USB %ls · Клавиатура · %ls",key,active?L"нет ответа о заряде":L"опрос по кнопке «Обнаружить»");
   if(!active||!r->sonix[0])continue;
   HANDLE f=CreateFileW(r->sonix,GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,FILE_FLAG_OVERLAPPED,NULL);
   if(f==INVALID_HANDLE_VALUE)continue;
   int level=sonixRead(f);CloseHandle(f);
   if(level>0){d->p=level;d->connected=1;swprintf(d->detail,180,L"USB %ls · Клавиатура · Заряд от приёмника",key);}
   else if(level==0)swprintf(d->detail,180,L"USB %ls · Клавиатура · Заряд неизвестен (режим 2.4G?)",key);
   continue;
  }
  swprintf(d->detail,180,L"USB %ls · Приёмник · %ls",key,active?L"нет ответа о заряде":L"опрос по кнопке «Обнаружить»");
  if(!active)continue;
  if(headset){
   const WCHAR*path=modern?r->modern:r->classic;
   if(!*path)continue;
   HANDLE f=CreateFileW(path,GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,FILE_FLAG_OVERLAPPED,NULL);
   if(f==INVALID_HANDLE_VALUE)continue;
   if(modern)d->p=g435(f);else{int mv=g435Classic(f);if(mv>=0)d->p=headsetPercent(mv);}
   CloseHandle(f);
   if(d->p>=0){d->est=1;d->connected=1;swprintf(d->detail,180,L"USB %ls · Оценка по напряжению",key);}
  }else{
   int feature=edge;HANDLE out=INVALID_HANDLE_VALUE,in=INVALID_HANDLE_VALUE;
   out=CreateFileW(feature?r->feature:r->output,GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,feature?0:FILE_FLAG_OVERLAPPED,NULL);
   if(feature&&r->input[0])in=CreateFileW(r->input,GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,FILE_FLAG_OVERLAPPED,NULL);
   U reply[17]={0};int got=ardorRead(out,in,feature,reply,17);
   if(out!=INVALID_HANDLE_VALUE)CloseHandle(out);if(in!=INVALID_HANDLE_VALUE)CloseHandle(in);
   int p=mouseLevel(reply,got);if(p>=0){d->p=p;d->charge=reply[5]>1&&reply[7];}
   if(d->p>=0){d->connected=1;swprintf(d->detail,180,L"USB %ls · %ls",key,d->charge?L"Заряжается":L"От батареи");}
  }
 }
}
static DWORD WINAPI scanThread(void*param){
 ZeroMemory(&next,sizeof(next));scanBT();receivers();PostMessageW(win,DONE,0,0);return 0;
}
static ULONGLONG last;
static void scan(int click){
 if(busy)return;
 if(!started)save(L"Started",1);started=busy=1;manual=click;active=click&&radio&&(!last||GetTickCount64()-last>30000);
 if(active)last=GetTickCount64();
 HANDLE t=CreateThread(NULL,0,scanThread,NULL,0,NULL);
 if(t)CloseHandle(t);else busy=0;
 InvalidateRect(win,NULL,FALSE);
}
#define BG RGB(32,35,44)
#define FG RGB(238,238,240)
#define GR RGB(76,80,93)
#define DIM RGB(181,187,201)
#define GREEN RGB(184,238,211)
static HDC dc;
static void box(int x,int y,int w,int h,COLORREF color){
 RECT r={x,y,x+w,y+h};SetDCBrushColor(dc,color);FillRect(dc,&r,GetStockObject(DC_BRUSH));
}
static void label(int x,int y,int width,LPCWSTR s,COLORREF c){
 RECT r={x,y,x+width,y+24};SetTextColor(dc,c);DrawTextW(dc,s,-1,&r,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
}
static void pixel(int x,int y,LPCWSTR s,int width,COLORREF c){
 int start=x;
 for(;*s;s++,x+=12){
  if(x+10>start+width){box(x-1,y+12,2,2,c);box(x+3,y+12,2,2,c);return;}
  if(*s==' '){x-=4;continue;}
  int k=0;while(glyph[k].ch&&glyph[k].ch!=*s)k++;
  if(!glyph[k].ch){WCHAR one[]={*s,0};label(x,y-5,14,one,c);continue;}
  for(int j=0;j<8;j++)for(int l=0;l<5;l++)if(glyph[k].rows[j]&(16>>l))box(x+l*2,y+2*j,2,2,c);
 }
}
static void batteryIcon(int x,int y,int p){
 box(x,y,34,18,FG);box(x+2,y+2,30,14,BG);box(x+34,y+5,3,8,FG);
 if(p>0)box(x+4,y+4,26*p/100+1,10,FG);
}
static int rows(void){return min(5,data.n-scroll);}
static void paint(void){
 PAINTSTRUCT ps;HDC out=BeginPaint(win,&ps);dc=CreateCompatibleDC(out);HBITMAP bmp=CreateCompatibleBitmap(out,460,height);
 HGDIOBJ prev=SelectObject(dc,bmp);SelectObject(dc,normal);SetBkMode(dc,TRANSPARENT);
 box(0,0,460,height,FG);box(2,2,456,height-4,BG);box(0,54,460,2,DIM);
 batteryIcon(20,19,70);pixel(74,20,settings?L"Настройки":L"Мои устройства",240,FG);
 pixel(330,20,settings?L"Назад":L"Меню",68,DIM);pixel(422,20,L"X",18,FG);
 WCHAR value[80];
 if(settings){
  pixel(24,79,L"Уведомления",300,FG);pixel(375,79,alerts?L"Вкл":L"Выкл",68,alerts?GREEN:DIM);
  label(25,118,260,L"Порог уведомлений",DIM);swprintf(value,80,L"%d%%",limit);pixel(295,123,L"-",20,FG);pixel(335,123,value,54,FG);pixel(409,123,L"+",20,FG);
  pixel(24,176,L"Автозапуск",300,FG);pixel(375,176,login?L"Вкл":L"Выкл",68,login?GREEN:DIM);
  pixel(24,226,L"Опрос USB вручную",300,FG);pixel(375,226,radio?L"Вкл":L"Выкл",68,radio?GREEN:DIM);
  label(24,252,410,L"Перед поиском поставьте звук на паузу.",DIM);
  label(24,275,410,L"Во время звонка оставьте опрос выключенным.",DIM);
  pixel(116,327,L"Завершить работу",250,FG);
 }else{
  int y=66;
  if(!data.n){
   pixel(90,110,busy?L"Идёт поиск...":started?L"Устройства не найдены":L"Мои устройства",320,FG);
   label(38,150,390,L"Подключите Bluetooth или USB-приёмник.",DIM);
  }
  for(int i=scroll;i<scroll+rows();i++){
   Device*d=data.d+i;
   batteryIcon(22,y+23,d->p);pixel(78,y+10,d->name,231,FG);
   if(d->p<0)label(78,y+32,230,L"Нет данных о заряде",DIM);
   else{box(78,y+41,217,8,GR);box(78,y+41,217*d->p/100,8,FG);}
   if(d->p<0)wcscpy(value,L"-");else swprintf(value,80,L"%ls%d%%",d->est?L"≈":L"",d->p);
   pixel(336,y+24,value,70,d->charge?GREEN:FG);
   label(425,y+19,22,expanded==i?L"−":L"+",FG);
   y+=66;
   if(expanded==i){box(14,y,432,60,RGB(23,26,34));label(23,y+4,412,d->name,FG);label(23,y+30,412,d->detail,DIM);y+=64;}
   box(20,y-1,420,1,GR);
  }
  box(24,height-79,412,44,DIM);box(26,height-77,408,40,BG);
  pixel(172,height-64,busy?L"Поиск...":L"Обнаружить",200,FG);
  label(25,height-31,410,data.n>5?L"Прокрутите список колёсиком мыши":stamp,DIM);
 }
 BitBlt(out,0,0,460,height,dc,0,0,SRCCOPY);SelectObject(dc,prev);DeleteObject(bmp);DeleteDC(dc);EndPaint(win,&ps);
}
static void arrange(void){
 height=settings?375:158+(data.n?66*rows():144)+(expanded>=0?64:0);
 POINT pt;GetCursorPos(&pt);MONITORINFO m={sizeof(m)};GetMonitorInfoW(MonitorFromPoint(pt,MONITOR_DEFAULTTONEAREST),&m);
 SetWindowPos(win,HWND_TOPMOST,m.rcWork.right-470,m.rcWork.bottom-height-10,460,height,SWP_NOACTIVATE);
 InvalidateRect(win,NULL,FALSE);
}
static void show(void){arrange();ShowWindow(win,SW_SHOW);SetForegroundWindow(win);}
static void refresh(void){
 busy=0;int selected=-1;WCHAR note[256]={0};ULONGLONG now=GetTickCount64();
 for(int i=0;i<next.n;i++){
  Device*d=next.d+i;
  for(int j=0;j<data.n;j++)if(!_wcsicmp(d->id,data.d[j].id)){
   d->latched=data.d[j].latched;
   if(j==expanded)selected=i;
   if(!active&&radio&&d->p<0&&last&&now-last<900000&&wcschr(d->id,L':')&&data.d[j].p>=0){
    d->p=data.d[j].p;d->est=data.d[j].est;wcscpy(d->detail,L"Последний замер USB · до 15 минут назад");
   }
  }
  if(alerts&&d->connected&&warn(d->p,limit,d->charge,&d->latched)){
   WCHAR line[96];swprintf(line,96,L"%.55ls  %ls%d%%\n",d->name,d->est?L"≈":L"",d->p);
   if(wcslen(note)+wcslen(line)<255)wcscat(note,line);
  }
 }
 if(*note){ni.uFlags=NIF_INFO;wcscpy(ni.szInfoTitle,L"Низкий заряд");wcscpy(ni.szInfo,note);ni.dwInfoFlags=NIIF_INFO;Shell_NotifyIconW(NIM_MODIFY,&ni);}
 data=next;scroll=min(scroll,max(0,data.n-5));expanded=selected>=scroll&&selected<scroll+5?selected:-1;
 SYSTEMTIME t;GetLocalTime(&t);swprintf(stamp,64,L"Обновлено в %02d:%02d  ·  Нажмите на устройство",t.wHour,t.wMinute);
 if(IsWindowVisible(win))arrange();
}
static void tray(void){
 ni.cbSize=sizeof(ni);ni.hWnd=win;ni.uID=1;ni.uFlags=NIF_ICON|NIF_MESSAGE|NIF_TIP;ni.uCallbackMessage=TRAY;
 ni.hIcon=LoadIconW(GetModuleHandleW(NULL),MAKEINTRESOURCEW(1));wcscpy(ni.szTip,L"Заряд · Мои устройства");
 Shell_NotifyIconW(NIM_ADD,&ni);
}
static void click(int x,int y){
 if(y<55){
  if(x>404){ShowWindow(win,SW_HIDE);return;}
  if(x>=310)settings=!settings;
 }else if(settings){
  if(y<108){alerts=!alerts;save(L"Alerts",alerts);}
  else if(y<155){limit=max(1,min(99,limit+(x>=390?1:x>=275&&x<328?-1:0)));save(L"Threshold",limit);}
  else if(y<209)startLogin();
  else if(y<253){radio=!radio;save(L"Radio",radio);}
  else if(y>=310){DestroyWindow(win);return;}
 }else if(y>=height-79&&y<height-34)scan(1);
 else{
  int top=66;
  for(int i=scroll;i<scroll+rows();i++){int end=top+66+(expanded==i?64:0);
   if(y>=top&&y<end){expanded=expanded==i?-1:i;break;}top=end;}
 }
 arrange();
}
static LRESULT CALLBACK proc(HWND h,UINT msg,WPARAM wp,LPARAM lp){
 if(msg==recreate&&recreate){tray();return 0;}
 switch(msg){
 case TRAY:
  if(lp==WM_LBUTTONUP){settings=0;show();}
  if(lp==WM_RBUTTONUP){
   HMENU menu=CreatePopupMenu();AppendMenuW(menu,0,1,L"Мои устройства");AppendMenuW(menu,0,2,L"Настройки");AppendMenuW(menu,0,3,L"Выход");
   POINT pt;GetCursorPos(&pt);SetForegroundWindow(h);int a=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_RIGHTBUTTON,pt.x,pt.y,0,h,NULL);DestroyMenu(menu);
   if(a==3)DestroyWindow(h);else if(a){settings=a==2;show();}
  }return 0;
 case WM_PAINT:paint();return 0;
 case WM_ERASEBKGND:return 1;
 case WM_ACTIVATE:
  if(LOWORD(wp)==WA_INACTIVE){if(focused)ShowWindow(h,SW_HIDE);focused=0;}else focused=1;
  return 0;
 case WM_KEYDOWN:if(wp==VK_ESCAPE)ShowWindow(h,SW_HIDE);return 0;
 case WM_LBUTTONUP:click(LOWORD(lp),HIWORD(lp));return 0;
 case WM_MOUSEWHEEL:if(!settings&&data.n>5){scroll=max(0,min(data.n-5,scroll+(GET_WHEEL_DELTA_WPARAM(wp)>0?-1:1)));expanded=-1;arrange();}return 0;
 case WM_TIMER:if(started)scan(0);return 0;
 case DONE:refresh();return 0;
 case WM_CLOSE:ShowWindow(h,SW_HIDE);return 0;
 case WM_DESTROY:Shell_NotifyIconW(NIM_DELETE,&ni);PostQuitMessage(0);return 0;
 }
 return DefWindowProcW(h,msg,wp,lp);
}
int WINAPI wWinMain(HINSTANCE app,HINSTANCE prev,LPWSTR args,int style){
 HANDLE lock=CreateMutexW(NULL,FALSE,L"Local\\ZaryadTrayV1");
 if(lock&&GetLastError()==ERROR_ALREADY_EXISTS){HWND h=FindWindowW(L"ZaryadTrayV1",NULL);if(h)PostMessageW(h,TRAY,1,WM_LBUTTONUP);return 0;}
 started=get(L"Started",0);limit=get(L"Threshold",20);if(limit<1||limit>99)limit=20;
 alerts=get(L"Alerts",0);radio=get(L"Radio",1);
 DWORD bytes=0;login=RegGetValueW(HKEY_CURRENT_USER,RUN,L"Zaryad",RRF_RT_REG_SZ,NULL,NULL,&bytes)==0;
 recreate=RegisterWindowMessageW(L"TaskbarCreated");
 WNDCLASSW cls={0};cls.hInstance=app;cls.lpszClassName=L"ZaryadTrayV1";cls.lpfnWndProc=proc;cls.hCursor=LoadCursor(NULL,IDC_ARROW);
 if(!RegisterClassW(&cls))return 1;
 normal=CreateFontW(-16,0,0,0,400,0,0,0,DEFAULT_CHARSET,0,0,0,0,L"Segoe UI");
 win=CreateWindowExW(WS_EX_TOOLWINDOW|WS_EX_TOPMOST,cls.lpszClassName,APP,WS_POPUP,0,0,460,302,NULL,NULL,app,NULL);
 if(!win)return 1;
 wcscpy(stamp,L"Поиск подключённых устройств");
 tray();SetTimer(win,1,60000,NULL);
 if(started)scan(0);
 if(!wcsstr(args,L"--tray"))show();
 MSG m;while(GetMessageW(&m,NULL,0,0)>0){TranslateMessage(&m);DispatchMessageW(&m);}
 return 0;
}
