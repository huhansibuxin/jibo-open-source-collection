#include "JBIconCore.h"
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
static unsigned long checks;
#define CHECK(x) do { assert(x); checks++; } while(0)
int main(void) {
 double bad[]={NAN,INFINITY,-INFINITY,-1,1.1};
 for(unsigned i=0;i<5;i++) CHECK(!JBIconCalculate(26,13,bad[i]).valid);
 CHECK(!JBIconCalculate(0,13,.5).valid); CHECK(!JBIconCalculate(26,0,.5).valid);
 CHECK(!JBIconCalculate(201,13,.5).valid); CHECK(!JBIconCalculate(26,101,.5).valid);
 CHECK(!JBIconCalculate(NAN,13,.5).valid); CHECK(!JBIconCalculate(26,INFINITY,.5).valid);
 uint32_t rng=38179;
 for(unsigned i=0;i<100000;i++) {
  rng=1664525*rng+1013904223;
  double w=8+(rng%19200)/100.0;
  rng=1664525*rng+1013904223;
  double h=5+(rng%9500)/100.0;
  rng=1664525*rng+1013904223;
  double v=(rng%10001)/10000.0;
  JBIconGeometry g=JBIconCalculate(w,h,v);
  CHECK(g.valid); CHECK(g.scale>0); CHECK(g.fillWidth>=0 && g.fillWidth<=34);
  CHECK(isfinite(g.x) && isfinite(g.y));
  CHECK(g.scale>=fmin(w/35.3,h/21.3));
  CHECK(g.scale<=1.08*fmin(w/35.3,h/21.3));
  CHECK(g.x+(0.7-0.525)*g.scale>=0); CHECK(g.y+(0.7-0.525)*g.scale>=0);
  CHECK(g.x+(33.3+0.525)*g.scale<=w); CHECK(g.y+(19.3+0.525)*g.scale<=h);
 }
 CHECK(JBIconSteps[0].op=='M'); CHECK(JBIconSteps[JBIconStepCount-1].op=='Z');
 for(size_t i=0;i<JBIconStepCount;i++) {
  CHECK(JBIconSteps[i].op=='M'||JBIconSteps[i].op=='L'||JBIconSteps[i].op=='C'||JBIconSteps[i].op=='Z');
  for(unsigned j=0;j<6;j++) CHECK(isfinite(JBIconSteps[i].p[j]));
 }
 CHECK(JBIconOutlineForRGB(0,0,0,1)==1);
 CHECK(JBIconOutlineForRGB(1,1,1,1)==0);
 CHECK(JBIconOutlineForRGB(.49,.49,.49,1)==1);
 CHECK(JBIconOutlineForRGB(.51,.51,.51,1)==0);
 CHECK(JBIconOutlineForRGB(.18,.81,.34,1)==-1);
 CHECK(JBIconOutlineForRGB(0,.4,1,1)==-1);
 CHECK(JBIconOutlineForRGB(1,1,1,0)==-1);
 CHECK(JBIconOutlineForRGB(NAN,0,0,1)==-1);
 CHECK(JBIconOutlineForRGB(0,INFINITY,0,1)==-1);
 CHECK(JBIconOutlineForRGB(-.1,0,0,1)==-1);
 CHECK(JBIconOutlineForRGB(1.1,1,1,1)==-1);
 CHECK(JBIconOutlineForRGB(0,0,0,1.1)==-1);
 CHECK(JBIconPercent(1.0)==100); CHECK(JBIconPercent(0.995)==100);
 CHECK(JBIconPercent(0.994)==99); CHECK(JBIconPercent(0.0)==0);
 CHECK(JBIconPercent(NAN)==-1); CHECK(JBIconPercent(-.01)==-1);
 CHECK(JBIconShouldPulse(.50,1)==1);
 CHECK(JBIconShouldPulse(.994,1)==1);
 CHECK(JBIconShouldPulse(.995,1)==0);
 CHECK(JBIconShouldPulse(1.0,1)==0);
 CHECK(JBIconShouldPulse(.50,0)==0);
 CHECK(JBIconShouldPulse(NAN,1)==0);
 const double popup[][2]={{390,844},{844,390},{320,568},{1024,1366}};
 for(unsigned i=0;i<sizeof(popup)/sizeof(popup[0]);i++) {
  JBPopupGeometry g=JBPopupCalculate(popup[i][0],popup[i][1]);
  CHECK(g.valid);CHECK(g.size>0 && g.size<=280);
  CHECK(fabs(g.x-(popup[i][0]-g.size)*.5)<1e-9);
  CHECK(fabs(g.y-(popup[i][1]-g.size)*.5)<1e-9);
  CHECK(fabs(g.labelX/g.size-.22)<1e-9);
  CHECK(fabs(g.labelY/g.size-.445)<1e-9);
  CHECK(fabs(g.labelWidth/g.size-.56)<1e-9);
  CHECK(fabs(g.labelHeight/g.size-.11)<1e-9);
  CHECK(fabs((g.labelY+g.labelHeight*.5)/g.size-.5)<1e-9);
  CHECK(g.fontSize>0 && g.fontSize<=18);
 }
 CHECK(!JBPopupCalculate(119,500).valid);
 CHECK(!JBPopupCalculate(500,119).valid);
 CHECK(!JBPopupCalculate(NAN,500).valid);
 printf("PASS %lu assertions / 100000 geometry cases + adaptive color, full-charge, centered popup cases\n",checks);
 return 0;
}
