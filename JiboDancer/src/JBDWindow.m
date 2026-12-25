#import "JBDWindow.h"
#import <QuartzCore/QuartzCore.h>
#import <stdlib.h>
@interface JBDDancerController ()
@property(nonatomic,readwrite)BOOL running;
@property(nonatomic,strong)UIWindow*window;
@property(nonatomic,strong)JBDDancerView*dancer;
@property(nonatomic,strong)NSTimer*timer;
@property(nonatomic,assign)JBDConfig config;
@end
static void JBDNotifyCallback(CFNotificationCenterRef center,void*observer,CFNotificationName name,const void*object,CFDictionaryRef info){JBDDancerController*c=(__bridge JBDDancerController*)observer;[c start];}
@implementation JBDDancerController
+ (instancetype)shared{static id x;static dispatch_once_t once;dispatch_once(&once,^{x=[self new];});return x;}
- (void)start{dispatch_async(dispatch_get_main_queue(),^{JBDSeedDefaultsIfNeeded();self.config=JBDReadConfig();if(!self.window){self.window=[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds];self.window.windowLevel=UIWindowLevelStatusBar+1;self.window.backgroundColor=UIColor.clearColor;UIViewController*vc=[UIViewController new];vc.view.backgroundColor=UIColor.clearColor;self.window.rootViewController=vc;self.dancer=[JBDDancerView new];[vc.view addSubview:self.dancer];UIPanGestureRecognizer*p=[[UIPanGestureRecognizer alloc]initWithTarget:self action:@selector(pan:)];[self.dancer addGestureRecognizer:p];UITapGestureRecognizer*d=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(doubleTap:)];d.numberOfTapsRequired=2;[self.dancer addGestureRecognizer:d];UITapGestureRecognizer*t=[[UITapGestureRecognizer alloc]initWithTarget:self action:@selector(singleTap:)];[t requireGestureRecognizerToFail:d];[self.dancer addGestureRecognizer:t];CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),(__bridge const void*)self,JBDNotifyCallback,CFSTR("com.zaka.jibodancer.prefs"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);}CGFloat s=self.config.size;self.dancer.frame=CGRectMake(self.config.anchorX*UIScreen.mainScreen.bounds.size.width-s/2,self.config.anchorY,s,s);self.dancer.style=self.config.style;self.dancer.tempo=self.config.tempo;self.dancer.alpha=self.config.opacity;self.window.hidden=!self.config.enabled;self.running=self.config.enabled;if(self.running)[self.dancer resume];else[self.dancer pause];[self.timer invalidate];self.timer=nil;if(self.running&&self.config.wander)self.timer=[NSTimer scheduledTimerWithTimeInterval:5 target:self selector:@selector(wander) userInfo:nil repeats:YES];});}
- (void)stop{[self.timer invalidate];self.timer=nil;[self.dancer pause];self.window.hidden=YES;self.running=NO;}
- (void)pokeJump{[self.dancer pokeJump];}
- (void)cycleStyle{JBDConfig c=self.config;NSInteger s=(c.style+1)%4;c.style=s;self.config=c;JBDSetValue(JBDKeyStyle,@(s));JBDPostPrefsChanged();}
- (void)singleTap:(id)x{if(self.config.tapJump)[self pokeJump];}
- (void)doubleTap:(id)x{[self cycleStyle];}
- (void)pan:(UIPanGestureRecognizer*)g{CGPoint d=[g translationInView:self.window];self.dancer.center=CGPointMake(self.dancer.center.x+d.x,self.dancer.center.y+d.y);[g setTranslation:CGPointZero inView:self.window];if(g.state==UIGestureRecognizerStateEnded){JBDSetValue(JBDKeyAnchorX,@(self.dancer.center.x/UIScreen.mainScreen.bounds.size.width));JBDSetValue(JBDKeyAnchorY,@(self.dancer.frame.origin.y));}}
- (void)wander{CGRect b=UIScreen.mainScreen.bounds;CGFloat s=self.dancer.bounds.size.width,x=s/2+arc4random_uniform((uint32_t)MAX(1,b.size.width-s)),y=b.size.height*.45+arc4random_uniform((uint32_t)MAX(1,b.size.height*.45-s));[UIView animateWithDuration:1.5 animations:^{self.dancer.center=CGPointMake(x,y);}];}
@end