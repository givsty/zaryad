#include <stdint.h>
#include <string.h>
typedef unsigned char U;
static int crc16(U *b,int n){
 uint16_t c=0;
 for(int i=0;i<n;i++){ c^=b[i]<<8;for(int j=0;j<8;j++) c=(c<<1)^((c&32768)?0x1021:0); }
 return c;
}
static int mouseLevel(U*b,int n){
 if(n<17||(b[0]!=8&&b[0]!=9)||b[1]!=4||b[2]||!b[5]||b[5]>10||b[6]>100)return -1;
 U sum=0;for(int i=0;i<17;i++)sum+=b[i];
 return sum==85?b[6]:-1;
}
// G435 receiver replies carry a little-endian millivolt value after marker 07 00 06.
// Different firmware revisions use different sequence bytes (0x82, 0x84, 0x85, ...).
static int headsetVoltage(U*b,int n){
 for(int i=0;i+6<n;i++)if(b[i]==7&&!b[i+1]&&b[i+2]==6&&(b[i+3]&0x80)&&!b[i+4]){
  int mv=b[i+5]+256*b[i+6];if(mv>=2800&&mv<=4400)return mv;
 }
 return -1;
}
static int headsetPercent(int mv){
 int v[][2]={{3400,0},{3600,8},{3700,18},{3750,30},{3810,50},{3900,68},{4000,82},{4100,92},{4200,100}};
 if(mv<2800||mv>4400)return -1;
 if(mv<3400)return 0;
 for(int j=1;j<9;j++)if(mv<=v[j][0])return v[j-1][1]+(mv-v[j-1][0])*(v[j][1]-v[j-1][1])/(v[j][0]-v[j-1][0]);
 return 100;
}
static int headsetLevel(U*b,int n){
 int mv=headsetVoltage(b,n);return mv<0?-1:headsetPercent(mv);
}
static int hasBytes(const U*b,int n,const U*part,int m){
 if(m<=0||n<m)return 0;
 for(int i=0;i+m<=n;i++)if(!memcmp(b+i,part,m))return 1;
 return 0;
}
// SONiX 2.4G keyboards: report ID 0, command 20 01, zero padding, byte-sum checksum last.
// The reply echoes 20 01 00 and carries the percentage in the following byte.
static void sonixQuery(U*b,int n){
 if(n<4)return;memset(b,0,n);b[1]=0x20;b[2]=0x01;
 unsigned sum=0;for(int i=1;i<n-1;i++)sum+=b[i];b[n-1]=(U)sum;
}
static int sonixLevel(const U*b,int n){
 const U*p=b;int m=n;
 if(m>=33&&!b[0]&&b[1]==0x20){p=b+1;m--;}
 if(m<4||p[0]!=0x20||p[1]!=0x01||p[2])return -1;
 return p[3]<=100?p[3]:-1;
}
static int warn(int p,int limit,int charging,int *latched){
 if(p<0)return 0;
 if(p>limit+2||charging)*latched=0;
 if(!charging&&p<=limit&&!*latched){*latched=1;return 1;}
 return 0;
}
