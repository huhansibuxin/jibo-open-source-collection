// JBDChoreo.m
#import "JBDChoreo.h"
#import <math.h>
#import <string.h>
static inline CGFloat clampv(CGFloat v, CGFloat a, CGFloat b){ return v<a?a:(v>b?b:v); }
JBDProportions JBDDefaultProportions(void){ JBDProportions p={.085,.030,.300,.170,.160,.240,.230,.055,.090}; return p; }
static JBDPose zeroPose(void){ JBDPose p; memset(&p,0,sizeof(p)); p.squash=1; return p; }
JBDPose JBDComputePose(NSInteger style,double t,CGFloat bpm){
    if(!(bpm>=30))bpm=108; if(!(t==t)||t<0)t=0;
    JBDPose p=zeroPose(); double ph=t*bpm/60.0; CGFloat s=sin(M_PI*ph), c=cos(M_PI*ph), q=sin(M_PI*2*ph), slow=sin(M_PI*ph*.5);
    p.rootY=.04*(.5-.5*c); p.squash=1-.065*(.5+.5*c); p.rootX=.07*slow; p.lean=.16*slow; p.spin=.05*s; p.headNod=.22*q; p.hipDrop=.28*(.5-.5*c); p.kneeOut=.30+.25*fabs(s);
    switch(style){
      case JBDStyleRobot:{ int n=(int)floor(ph*4); CGFloat g=(n%2)?-1:1; p.lean=.14*g;p.rootX=.05*g;p.headNod=.28*g;p.squash=1-(n%4==0?.05:0);p.armLA=(n%4==0||n%4==1)?-1.6:-.25;p.armRA=(n%4==2)?1.6:.95;p.elbowL=(n%4==2)?-.9:-.1;p.elbowR=.15;break; }
      case JBDStyleDisco:{ BOOL left=((int)floor(ph/2))%2==0;p.lean=.22*s;p.rootX=.10*s;p.hipDrop=.34*(.5-.5*c);if(left){p.armLA=-2.5;p.elbowL=-.05;p.armRA=.6;p.elbowR=1.0;}else{p.armRA=2.5;p.elbowR=.05;p.armLA=-.6;p.elbowL=-1.0;}break; }
      case JBDStyleMania:{ p.rootY=.07*fabs(q);p.lean=.30*slow;p.spin=.25*s;p.headNod=.35*q;p.kneeOut=.48+.32*fabs(q);p.armLA=-1.2+1.8*q;p.armRA=1.2+1.8*cos(M_PI*2*ph);p.elbowL=-.3-.5*fabs(s);p.elbowR=.3+.5*fabs(s);break; }
      default:{ p.armLA=-.9+.75*q;p.armRA=.9+.75*q;p.elbowL=-.5-.35*(.5+.5*q);p.elbowR=.5+.35*(.5-.5*q);break; }
    }
    p.footLiftL=.04*fmax(0,s);p.footLiftR=.04*fmax(0,-s);p.footShiftL=-.025*fmax(0,slow);p.footShiftR=.025*fmax(0,-slow);return p;
}
JBDPose JBDBlendPose(JBDPose a,JBDPose b,CGFloat k){ k=clampv(k,0,1); JBDPose o=a; o.lean=a.lean+(b.lean-a.lean)*k;o.headNod=a.headNod+(b.headNod-a.headNod)*k;o.hipDrop=a.hipDrop+(b.hipDrop-a.hipDrop)*k;o.kneeOut=a.kneeOut+(b.kneeOut-a.kneeOut)*k;o.armLA=a.armLA+(b.armLA-a.armLA)*k;o.armRA=a.armRA+(b.armRA-a.armRA)*k;o.elbowL=a.elbowL+(b.elbowL-a.elbowL)*k;o.elbowR=a.elbowR+(b.elbowR-a.elbowR)*k;o.rootX=a.rootX+(b.rootX-a.rootX)*k;o.rootY=a.rootY+(b.rootY-a.rootY)*k;o.squash=a.squash+(b.squash-a.squash)*k;o.spin=a.spin+(b.spin-a.spin)*k;o.footLiftL=a.footLiftL+(b.footLiftL-a.footLiftL)*k;o.footLiftR=a.footLiftR+(b.footLiftR-a.footLiftR)*k;o.footShiftL=a.footShiftL+(b.footShiftL-a.footShiftL)*k;o.footShiftR=a.footShiftR+(b.footShiftR-a.footShiftR)*k;return o; }
