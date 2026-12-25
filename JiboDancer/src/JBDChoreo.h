#ifndef JBD_CHOREO_H
#define JBD_CHOREO_H
#import "JBDCommon.h"
typedef struct { CGFloat headR,neck,torso,upperArm,foreArm,thigh,shin,hipHalf,shoulderHalf; } JBDProportions;
typedef struct { CGFloat lean,headNod,hipDrop,kneeOut,armLA,armRA,elbowL,elbowR,rootX,rootY,squash,spin,footLiftL,footLiftR,footShiftL,footShiftR; } JBDPose;
JBDProportions JBDDefaultProportions(void);
JBDPose JBDComputePose(NSInteger style,double time,CGFloat bpm);
JBDPose JBDBlendPose(JBDPose a,JBDPose b,CGFloat amount);
#endif
