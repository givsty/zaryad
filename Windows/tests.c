#include "protocol.h"
#include <assert.h>
#include <stdio.h>
int main(void){
 int l=0;
 assert(!warn(-1,20,0,&l));assert(warn(20,20,0,&l));assert(!warn(15,20,0,&l));
 assert(!warn(22,20,0,&l));assert(!warn(20,20,0,&l));assert(!warn(23,20,0,&l));
 assert(warn(19,20,0,&l));assert(!warn(7,20,1,&l));assert(warn(8,20,0,&l));
 U a[17]={9,4,0,0,0,2,40,0};a[16]=30;assert(mouseLevel(a,17)==40);
 for(int i=0;i<17;i++)assert(mouseLevel(a,i)<0);
 a[6]=100;assert(mouseLevel(a,17)<0);
 assert(crc16((U*)"123456789",9)==0x31c3);
 U b[]={7,0,6,0x85,0,0xe2,14};assert(headsetLevel(b,7)==50);
 int prev=0;for(int mv=2700;mv<4500;mv++){b[5]=mv;b[6]=mv>>8;int p=headsetLevel(b,7);
 if(mv<2800||mv>4400)assert(p<0);else{assert(p>=prev&&p<=100);prev=p;}}
 // Captured replies from this PC's 25A7:FA7C receiver (battery 95%, not charging).
 U ardor[]={9,4,0,0,0,2,95,0,0,0,0,0,0,0,0,0,231};
 assert(mouseLevel(ardor,17)==95);
 // G435 0ACB feature report: the first voltage marker is invalid (279 mV), the second is 3879 mV.
 U classic[]={6,0x50,0x49,1,0xc3,0x90,0x5c,0x56,2,7,0,6,0x84,0,0x27,0x0f,0,0,0xff};
 assert(headsetVoltage(classic,19)==3879);assert(headsetPercent(3879)==63);
 U invalid[]={7,0,6,0x82,0,0x17,0x01};assert(headsetVoltage(invalid,7)<0);
 U status[]={6,0x50,0x49,0x0e,0xc2,0,0,0,0,2,0,0xe3,1};U ok[]={2,0,0xe3,1};
 assert(hasBytes(status,sizeof(status),ok,4));
 U ack[]={6,0x5a};
 assert(hasBytes(ack,sizeof(ack),(U[]){6,0x5a},2)&&!hasBytes(ack,sizeof(ack),ok,4));
 // Attack Shark X85 (SONiX 0C45:FEFE): request checksum and actual 90% reply captured on this PC.
 U sonixReq[33];sonixQuery(sonixReq,33);
 assert(!sonixReq[0]&&sonixReq[1]==0x20&&sonixReq[2]==1&&sonixReq[32]==0x21);
 for(int i=3;i<32;i++)assert(!sonixReq[i]);
 U sonixReply[33]={[0]=0,[1]=0x20,[2]=0x01,[3]=0,[4]=0x5a,[32]=0x7b};
 assert(sonixLevel(sonixReply,33)==90);assert(sonixLevel(sonixReply+1,32)==90);
 sonixReply[4]=0;assert(sonixLevel(sonixReply,33)==0);
 sonixReply[4]=101;assert(sonixLevel(sonixReply,33)<0);
 sonixReply[4]=90;sonixReply[2]=2;assert(sonixLevel(sonixReply,33)<0);
 assert(sonixLevel(sonixReply,4)<0);
 puts("OK");
}
