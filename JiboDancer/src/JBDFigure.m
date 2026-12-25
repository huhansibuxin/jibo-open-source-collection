#import "JBDWindow.h"
#import "JBDChoreo.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
static CGPoint JBDPt(CGPoint p,CGFloat l,CGFloat a){return CGPointMake(p.x+l*sinf(a),p.y+l*cosf(a));}
@interface JBDDancerView ()
@property(nonatomic,strong)CADisplayLink*link;@property(nonatomic,strong)NSMutableArray<CAShapeLayer*>*parts;@property(nonatomic,strong)CAShapeLayer*head;@property(nonatomic,assign)CFTimeInterval start,phase;@property(nonatomic,assign)CGFloat jump;
@end
@implementation JBDDancerView
- (instancetype)initWithFrame:(CGRect)f{if((self=[super initWithFrame:f])){self.backgroundColor=UIColor.clearColor;self.parts=[NSMutableArray array];for(int i=0;i<8;i++){CAShapeLayer*l=[CAShapeLayer layer];l.fillColor=UIColor.clearColor.CGColor;l.strokeColor=(i==0?[UIColor orangeColor]:UIColor.whiteColor).CGColor;l.lineCap=kCALineCapRound;l.lineWidth=6;[self.layer addSublayer:l];[self.parts addObject:l];}self.head=[CAShapeLayer layer];self.head.fillColor=UIColor.systemYellowColor.CGColor;self.head.strokeColor=UIColor.whiteColor.CGColor;self.head.lineWidth=2;[self.layer addSublayer:self.head];self.tempo=108;}return self;}
- (void)resume{if(self.link)return;self.start=CACurrentMediaTime()-self.phase;self.link=[CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];[self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];}
- (void)pause{[self.link invalidate];self.link=nil;}
- (void)pokeJump{self.jump=1;}
- (void)setStyleOverride:(NSInteger)s{self.style=s%4;}
- (void)tick:(CADisplayLink*)l{self.phase=l.timestamp-self.start;self.jump=MAX(0,self.jump-.025);[self setNeedsLayout];}
- (void)layoutSubviews{[super layoutSubviews];CGFloat w=self.bounds.size.width,h=self.bounds.size.height,u=MIN(w,h)*.72;JBDPose p=JBDComputePose(self.style,self.phase,self.tempo);CGPoint hip=CGPointMake(w*.5+p.rootX*u,h*.60+p.rootY*u-self.jump*u*.15),sh=CGPointMake(hip.x-p.lean*u*.1,hip.y-u*.30),head=CGPointMake(sh.x,sh.y-u*.10+p.headNod*u*.03);CGFloat r=u*.075;self.head.path=[UIBezierPath bezierPathWithOvalInRect:CGRectMake(head.x-r,head.y-r,2*r,2*r)].CGPath;CGPoint ls=CGPointMake(sh.x-u*.09,sh.y),rs=CGPointMake(sh.x+u*.09,sh.y),le=JBDPt(ls,u*.16,p.armLA),re=JBDPt(rs,u*.16,p.armRA),lh=JBDPt(le,u*.14,p.armLA+p.elbowL),rh=JBDPt(re,u*.14,p.armRA+p.elbowR),lk=CGPointMake(hip.x-u*.06,hip.y+u*.19),rk=CGPointMake(hip.x+u*.06,hip.y+u*.19),lf=CGPointMake(lk.x,lk.y+u*.20-u*p.footLiftL),rf=CGPointMake(rk.x,rk.y+u*.20-u*p.footLiftR);CGPoint a[]={CGPointMake(sh.x-u*.07,sh.y),ls,le,rs,re,hip,lk,hip},b[]={CGPointMake(sh.x+u*.07,sh.y),le,lh,re,rh,lk,lf,rk};for(int i=0;i<8;i++){UIBezierPath*q=[UIBezierPath bezierPath];[q moveToPoint:a[i]];[q addLineToPoint:b[i]];self.parts[i].path=q.CGPath;self.parts[i].lineWidth=MAX(3,u*.045);}UIBezierPath*t=[UIBezierPath bezierPath];[t moveToPoint:sh];[t addLineToPoint:hip];self.parts[0].path=t.CGPath;UIBezierPath*legs=[UIBezierPath bezierPath];[legs moveToPoint:hip];[legs addLineToPoint:lk];[legs addLineToPoint:lf];[legs moveToPoint:hip];[legs addLineToPoint:rk];[legs addLineToPoint:rf];self.parts[5].path=legs.CGPath;}
@end
