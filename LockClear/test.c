#include "Policy.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static unsigned checks;
#define TEST(a) do {assert((a)); ++checks;} while (0)

int main(void) {
    // The two positions are independent: changing one must not arm the other.
    for(int on=0;on<2;on++)for(int p=-2;p<=4;p++)for(int b=-2;b<=3;b++){
        bool expected = on && ((b==0 && (p==0 || p==2)) || (b==1 && (p==1 || p==2)));
        TEST(LCChosen(on,p,b)==expected);
    }
    for(int mask=0;mask<16;mask++){
        LCGate gate={.last=-10,.running=mask&8};
        bool pass=LCStart(&gate,mask&1,mask&2,mask&4,100.0);
        TEST(pass==(mask==7));
        TEST(gate.last==(pass ? 100.0 : -10.0));
        TEST(gate.running==(pass || (mask&8)));
    }
    LCGate gate={.last=-10};
    TEST(!LCStart(&gate,1,1,1,NAN));
    TEST(!LCStart(&gate,1,1,1,-0.5));
    TEST(LCStart(&gate,1,1,1,0.0));
    TEST(!LCStart(&gate,1,1,1,1.0));
    LCFinish(&gate);
    TEST(!LCStart(&gate,1,1,1,0.719));
    TEST(LCStart(&gate,1,1,1,0.720));
    LCFinish(&gate);
    int fired=0;
    for(int i=0;i<=2000;i++){
        double now=10+i*0.001;
        double previous=gate.last;
        if(LCStart(&gate,1,1,1,now)){
            TEST(now-previous>=.72);fired++;
            TEST(!LCStart(&gate,1,1,1,now+1.0));
            LCFinish(&gate);
        }else TEST(now-previous<.72);
    }
    TEST(fired==3);
    uint64_t samples[]={0,1,2,64,UINT64_MAX};
    for(int mask=0;mask<8;mask++)for(int i=0;i<5;i++){
        bool method=mask&1, busy=mask&2, known=mask&4;
        LCDecision a=LCAction(method,busy,known,samples[i]);
        TEST((a==LCUnavailable)==!method);
        TEST((a==LCInFlight)==(method && busy));
        TEST((a==LCEmpty)==(method && !busy && known && !samples[i]));
        TEST((a==LCDispatch)==(method && !busy && (!known || samples[i])));
    }
    printf("Policy: %u tests passed (position, visibility, activation, re-entry, rapid taps, dispatch)\n",checks);
}
