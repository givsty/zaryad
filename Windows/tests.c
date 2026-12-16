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
 puts("OK");
}
