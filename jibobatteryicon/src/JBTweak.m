#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <math.h>
#include <string.h>
#include <stdarg.h>
#include <stdlib.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#include <signal.h>
#include <limits.h>
#include <sys/stat.h>
#include <notify.h>
#include <stdatomic.h>
#include <dlfcn.h>
#include "JBIconCore.h"
#include "JBSignalDraw.h"
#include "JBCellularDraw.h"
#include "JBWifiDraw.h"
#include "JBDuoDraw.h"
#import "JBDuoBarView.h"

static const char JBStateKey=0;
static const char JBCallKey=0;
static const char JBRetryKey=0;
static BOOL JBEnabled=YES;
/* 1.0.12 user-tunable placement + native text switch */
static BOOL JBShowDigits=YES;
static BOOL JBFontSystem=NO;
static BOOL JBChargeAnim=YES;   /* 1.0.14: 充电动画总开关（闪电呼吸 + 晃电池） */
static double JBSpeed=1.0;      /* 1.0.14: 动画速度倍数，越大越快 */  /* 1.0.13: 用系统默认字体而不是窄体 HelveticaNeue */
static double JBFontCap=8.9;
static double JBPercentDX=0.0;
static double JBPercentDY=4.3;
static double JBBatteryScale=1.0;   /* 1.0.33: 电池整体缩放 0.50-1.30，挂独立 scaleLayer，避开 container 抖动 transform */
/* 1.0.33 正式版：信号/蜂窝/电池「图标整体」位置微调（pt，相对宿主中心或电池容器原点）。
 * 注意 JBPercentDX/DY 只移动电池内百分比数字，与下面电池整体偏移互不影响。 */
static double JBBatOffX=0.0, JBBatOffY=0.0;
static double JBSigOffX=0.0, JBSigOffY=0.0;
static double JBCellOffX=0.0, JBCellOffY=0.0;

/* ---- 1.0.42 iPhone Duo 三合一聚合图标（互斥接管电池/WiFi/信号/蜂窝） ---- */
static BOOL JBDuoEnabled=NO;
static double JBDuoScale=1.0;
static double JBDuoOffX=0.0, JBDuoOffY=0.0;
static double JBDuoCenterX=0.0, JBDuoCenterY=0.0;
static int JBDuoNumPos=0;
static double JBDuoFontScale=1.0;
static BOOL JBDuoBolt=NO;
static BOOL JBDuoStateColor=NO;
static BOOL JBDuoNetType=NO;
static BOOL JBDuoAdaptiveColor=YES;   /* 1.0.43#37 自适应黑白，默认开：深底白图标/浅底黑图标 */
/* 颜色三段（自适应/白/黑）+ 飞行模式 */
static int JBDuoColorMode=0;          /* 0自适应 1白 2黑（缺省由 DuoAdaptiveColor 迁移；旧值3自定义归并到0） */
static BOOL JBDuoAirplane=YES;        /* 飞行模式环心显示飞机，默认开 */
/* 前向声明：采集/下发实现位于 JBWifInstall 之后（依赖 JBIsCharging /
 * JBSigReadBars / JBCellReadText 等后定义的 static 函数），但四个 Apply
 * 在更靠前的位置就要调用，故在此先声明。 */
static void JBDuoOnBatteryLayout(UIView *host);
static void JBDuoCollectSignal(UIView *host);
static void JBDuoCollectWifi(UIView *host);
static void JBDuoCollectCell(UIView *host);
static void JBDuoApplyPrefs(void);

/* ---- 0.1.5 diagnostics: append-only log for on-device verification ---- */
static const char JBLogPath[]="/var/mobile/Library/Logs/JiboBatteryIcon.log";
/* C-only logger: the Foundation version ran inside a dyld initializer and
   crashed SpringBoard on 0.1.7, so nothing here touches ObjC. */
static void JBLog(const char *format,...) __attribute__((format(printf,1,2)));
static void JBLog(const char *format,...) {
 FILE *file=fopen(JBLogPath,"a");
 if(!file) return;
 time_t now=time(NULL);
 struct tm stamp;
 localtime_r(&now,&stamp);
 fprintf(file,"%04d-%02d-%02d %02d:%02d:%02d ",stamp.tm_year+1900,stamp.tm_mon+1,stamp.tm_mday,stamp.tm_hour,stamp.tm_min,stamp.tm_sec);
 va_list args; va_start(args,format); vfprintf(file,format,args); va_end(args);
 fputc('\n',file); fclose(file);
}

/* 0.3.5: this image must not carry __cfstring literals. On 16.0.x rootless the
 * pointers in our own __cfstring section were left unauthenticated and the first
 * system call that took one of them died with a PAC fault. Every string below is
 * therefore built at runtime from a plain C literal: NSString only ever appears
 * through a class reference and a selector, both of which are bound correctly. */
static NSString *JBStr(const char *text) {
 return text?[NSString stringWithUTF8String:text]:nil;
}
static void JBProbeAdapter(void *context);
static void JBProbeHideAdapter(void *context);
static void JBApplyRetainedAdapter(void *context);
static SEL JBSel(const char *name) {
 return sel_registerName(name);
}
static CFStringRef JBCFStr(const char *text) __attribute__((unused));
static CFStringRef JBCFStr(const char *text) {
 return text?(CFStringRef)CFBridgingRetain(JBStr(text)):NULL;
}

static CFStringRef JBDomain;
static CFStringRef JBChanged;
static CFStringRef JBRespringNote;
static void JBDomainInit(void) {
 if(JBDomain) return;
 JBDomain=JBCFStr("local.jibo.batteryicon");
 JBChanged=JBCFStr("local.jibo.batteryicon/changed");
 JBRespringNote=JBCFStr("local.jibo.batteryicon/respring");
}
static BOOL JBShouldLog(NSString *key,NSInteger limit) {
 static NSMutableDictionary *counts;
 if(!counts) counts=[NSMutableDictionary dictionary];
 NSInteger n=[counts[key] integerValue];
 if(n>=limit) return NO;
 counts[key]=@(n+1);
 return YES;
}

/* ---- 0.1.6 on-screen load probe: if this banner renders, the dylib is
   injected into SpringBoard and the remaining problem is hook/geometry. ---- */
static UILabel *JBProbeLabel;
static void JBRunProbe(void) {
 if(JBProbeLabel) return;
 UIWindow *window=nil;
 for(UIWindow *candidate in UIApplication.sharedApplication.windows)
  if(candidate.bounds.size.width>0 && candidate.bounds.size.height>0) {window=candidate;break;}
 if(!window) {
  for(UIScene *scene in UIApplication.sharedApplication.connectedScenes)
   if([scene isKindOfClass:UIWindowScene.class] && scene.activationState==UISceneActivationStateForegroundActive) {window=[[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];window.hidden=NO;break;}
 }
 if(!window) {dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.0*NSEC_PER_SEC)),dispatch_get_main_queue(),NULL,JBProbeAdapter);return;}
 CGFloat width=window.bounds.size.width;
 UILabel *label=[[UILabel alloc] initWithFrame:CGRectMake(0,90,width,54)];
 label.backgroundColor=[UIColor colorWithRed:0.83 green:0.12 blue:0.12 alpha:0.95];
 label.textColor=UIColor.whiteColor;
 label.textAlignment=NSTextAlignmentCenter;
 label.font=[UIFont boldSystemFontOfSize:15];
 label.numberOfLines=2;
 label.text=JBStr("季伯状态栏 1.0.44 已注入 SpringBoard");
 JBProbeLabel=label;
 [window addSubview:label];
 JBLog("probe banner shown in %s (%.0fx%.0f)",object_getClassName(window),width,window.bounds.size.height);
 dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(3.0*NSEC_PER_SEC)),dispatch_get_main_queue(),NULL,JBProbeHideAdapter);
}
static void JBProbeHideAdapter(void *context) {
 (void)context;
 [JBProbeLabel removeFromSuperview]; JBProbeLabel=nil;
}

static void JBLogClasses(void) {
 int count=objc_getClassList(NULL,0);
 if(count<=0) return;
 Class *classes=(Class *)malloc(sizeof(Class)*(size_t)count);
 if(!classes) return;
 count=objc_getClassList(classes,count);
 for(int i=0;i<count;i++) {
  Class cls=classes[i]; const char *name=class_getName(cls);
  if(!name || !strstr(name,"Battery")) continue;
  Class super=class_getSuperclass(cls);
  BOOL view=super && [cls isSubclassOfClass:UIView.class];
  BOOL getter=class_getInstanceMethod(cls,JBSel("chargePercent"))!=NULL;
  BOOL setter=class_getInstanceMethod(cls,JBSel("setChargePercent:"))!=NULL;
  BOOL body=class_getInstanceVariable(cls,"_bodyLayer")!=NULL;
  BOOL fill=class_getInstanceVariable(cls,"_fillLayer")!=NULL;
  BOOL pin=class_getInstanceVariable(cls,"_pinLayer")!=NULL;
  BOOL layout=class_getInstanceMethod(cls,@selector(layoutSubviews))!=NULL;
  JBLog("class %s view=%d get=%d set=%d layout=%d ivars:%d%d%d super=%s",name,view,getter,setter,layout,body,fill,pin,super?class_getName(super):"-");
 }
 free(classes);
}
static NSHashTable<UIView *> *JBHosts;

/* ---- 1.0.16 外观参数（形状 / 配色 / 描边 / 低电量 / 呼吸 / 数字描边 / 满电高光 / 弹窗时长） */
static int JBShape=0;
static int JBTheme=0;
static int JBStroke=1;
static BOOL JBWaterFill=NO;   /* 1.0.31: 液体水位填充（从下往上涨） */
static BOOL JBGlossOn=YES;    /* 1.0.31: 玻璃高光 + 竖向渐变 */
static int JBSpinWhen=1;      /* 0 常亮 1 仅充电 2 仅低电 3 充满脉冲 4 关闭 */
static double JBSpinSeconds=3.0;
static int JBSpinAxis=0;      /* 0 = 3D 翻面（绕竖轴），1 = 平面自转 */
static char JBSpinKey;
static char JBScaleKey;   /* 1.0.33: 电池整体缩放层 container->scaleLayer->spin */
static BOOL JBLowColor=YES;
static BOOL JBChargeBreath=YES;
static BOOL JBDigitStroke=YES;
static BOOL JBFullGlow=YES;
typedef struct { double r,g,b; } JBColor;
static JBColor JBThemeFill(void) {
 /* 1.0.26 枪械形状自带签名色（火麒麟红 / 雷神蓝 / 幻神紫）；只有「经典绿」这个默认档
  * 会让位给签名色，用户主动挑了别的填充颜色仍按挑选的来 */
 if(JBTheme==0) {
  double r=0,g=0,b=0;
  if(JBIconShapeRGB(JBShape,&r,&g,&b)) {JBColor c={r,g,b};return c;}
 }
 switch(JBTheme) {
  case 1: {JBColor c={0.302,0.878,0.561};return c;}
  case 2: {JBColor c={0.353,0.784,0.980};return c;}
  case 3: {JBColor c={1.000,0.690,0.227};return c;}
  case 4: {JBColor c={0.690,0.549,1.000};return c;}
  case 5: {JBColor c={0.960,0.310,0.150};return c;}
  case 6: {JBColor c={0.062,0.062,0.072};return c;}
  case 7: {JBColor c={0.640,0.670,0.720};return c;}
  case 8: {JBColor c={0.980,0.630,0.720};return c;}
  default: {JBColor c={0.180,0.810,0.340};return c;}
 }
}
static JBColor JBColorLow(void) { JBColor c={1.000,0.345,0.345}; return c; }
/* 黑色填充时数字固定用近白，否则浅色状态栏下会被判成"深底浅字"里的深字，
 * 黑字压黑底直接看不见。 */
static CGFloat JBInkWhite(BOOL dark) { return dark?0.08:0.97; }

/* Per-host rendering state is stored in Foundation collections to avoid
 * registering custom Objective-C classes inside SpringBoard. */
static NSString *JBContainerKey;
static NSString *JBFillKey;
static NSString *JBOutlineKey;
static NSString *JBClipKey;
static NSString *JBSnapshotsKey;
static NSString *JBLabelKey;
static NSString *JBLabelHiddenKey;
static NSString *JBSuppressedKey;
static NSString *JBBoltKey;
static NSString *JBSlotKey;
static NSString *JBFaceKey;
static NSString *JBShineKey;
static NSString *JBBarKey;
static NSString *JBTextKey;
static NSString *JBBoltAnimationKey;
static NSString *JBPctCacheKey;
static NSString *JBInkCacheKey;
static NSString *JBGeomCacheKey;
static NSString *JBFontCapCacheKey;
static NSString *JBChargeCacheKey;
static NSString *JBGlowKey;
static NSString *JBGlowAnimationKey;
static NSString *JBBreathAnimationKey;
static NSString *JBBlinkAnimationKey;
static NSString *JBGlowDoneKey;
static NSString *JBShadeKey;
static NSString *JBShadeMaskKey;
static NSString *JBSplitCacheKey;
static double JBPixelScale(void){ double sc=UIScreen.mainScreen.scale; return sc>0?sc:3.0; }
static double JBSnap(double v,double sc){ return round(v*sc)/sc; }
static NSString *JBMaskKey;
static NSString *JBSpanKey;
static NSString *JBShineAnimationKey;
static NSString *JBPulseKey;
static NSString *JBPulseAnimationKey;
/* Runtime-built keys: no string literal is allowed to live in this image. */
static void JBKeysInit(void) {
 if(JBContainerKey) return;
 JBContainerKey=JBStr("container");JBFillKey=JBStr("fill");JBOutlineKey=JBStr("outline");
 JBClipKey=JBStr("clip");JBSnapshotsKey=JBStr("snapshots");JBLabelKey=JBStr("label");
 JBLabelHiddenKey=JBStr("labelHidden");JBSuppressedKey=JBStr("suppressed");
 JBPulseKey=JBStr("pulse");JBPulseAnimationKey=JBStr("JiboBatteryPulse");
 JBBoltKey=JBStr("bolt");JBSlotKey=JBStr("slot");JBFaceKey=JBStr("face");JBShineKey=JBStr("shine");JBBarKey=JBStr("bar");
 JBMaskKey=JBStr("shineMask");JBSpanKey=JBStr("span");JBShineAnimationKey=JBStr("JiboBatteryShine");
 JBTextKey=JBStr("percentText");JBBoltAnimationKey=JBStr("JiboBatteryBolt");
 JBPctCacheKey=JBStr("pctCache");JBChargeCacheKey=JBStr("chargeCache");
 JBInkCacheKey=JBStr("inkCache");JBGeomCacheKey=JBStr("geomCache");JBFontCapCacheKey=JBStr("capCache");
 JBGlowKey=JBStr("glow");JBGlowAnimationKey=JBStr("JiboBatteryGlow");
 JBBreathAnimationKey=JBStr("JiboBatteryBreath");JBBlinkAnimationKey=JBStr("JiboBatteryLowBlink");
 JBGlowDoneKey=JBStr("glowDone");
 JBShadeKey=JBStr("shade");JBShadeMaskKey=JBStr("shadeMask");JBSplitCacheKey=JBStr("splitCache");}

static BOOL JBSignature(Class c, SEL s, const char *ret, const char *arg) {
 Method m=class_getInstanceMethod(c,s);
 if(!m) return NO;
 NSMethodSignature *sig=[NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)];
 return sig && strcmp(sig.methodReturnType,ret)==0 && sig.numberOfArguments==(arg?3:2)
        && (!arg || strcmp([sig getArgumentTypeAtIndex:2],arg)==0);
}
static id JBObjectGetter(id object, NSString *name) {
 SEL sel=NSSelectorFromString(name);
 if(!JBSignature(object_getClass(object),sel,"@",NULL)) return nil;
 return ((id(*)(id,SEL))objc_msgSend)(object,sel);
}
static BOOL JBScalarGetter(id object,SEL sel,long long *value) {
 Method m=class_getInstanceMethod(object_getClass(object),sel);
 if(!m) return NO;
 NSMethodSignature *sig=[NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)];
 if(!sig || sig.numberOfArguments!=2) return NO;
 const char *t=sig.methodReturnType;
 if(!t || !strchr("cCsSiIlLqQB",t[0])) return NO;
 *value=((long long(*)(id,SEL))objc_msgSend)(object,sel);
 return YES;
}
/* 1.0.43#38 稳定性：SpringBoard 内不要用 UIDevice.batteryMonitoringEnabled
 * （竞品 DuoBar 实测会 re-enter SBBacklightController 引发间歇注销），改用
 * IOKit 电源源纯 C 读取。IOPSCopyPowerSourcesInfo / IOPSCopyPowerSourcesList /
 * IOPSGetPowerSourceDescription 三个函数由 -framework IOKit 导出（GHA 链接已
 * 验证可解析）；但 iOS IOKit 存根不导出 kIOPS 系列全局 CFString 常量——
 * iPhoneOS18.5.sdk 把它们声明为 extern 变量，链接期报 undefined symbol。
 * 因此这里不引用这些标识符，改用 Apple IOPSKeys.h 的公开稳定键名在运行时
 * 构造 CFString（字典按字符串内容匹配，不要求常量指针相同）：
 *   kIOPSIsChargingKey        = "Is Charging"
 *   kIOPSPowerSourceStateKey  = "Power Source State"
 *   kIOPSACPowerValue         = "AC Power"
 * 另：SB 注入侧不使用 CFSTR 或 Objective-C 字符串字面量，统一用
 * CFStringCreateWithCString 运行时构造。 */
extern CFTypeRef IOPSCopyPowerSourcesInfo(void);
extern CFArrayRef IOPSCopyPowerSourcesList(CFTypeRef blob);
extern CFDictionaryRef IOPSGetPowerSourceDescription(CFTypeRef blob, CFTypeRef source);

/* IOKit 电源源：充电中或接 AC 电源即视为充电（纯 C，SB 安全）。 */
static BOOL JBIOIsCharging(void) {
 CFStringRef kCharging=CFStringCreateWithCString(NULL,"Is Charging",kCFStringEncodingUTF8);
 CFStringRef kState=CFStringCreateWithCString(NULL,"Power Source State",kCFStringEncodingUTF8);
 CFStringRef kAC=CFStringCreateWithCString(NULL,"AC Power",kCFStringEncodingUTF8);
 BOOL charging=NO;
 CFTypeRef blob=IOPSCopyPowerSourcesInfo();
 if(blob) {
  CFArrayRef list=IOPSCopyPowerSourcesList(blob);
  if(list) {
   CFIndex n=CFArrayGetCount(list);
   for(CFIndex i=0;i<n;i++) {
    CFDictionaryRef d=IOPSGetPowerSourceDescription(blob,CFArrayGetValueAtIndex(list,i));
    if(!d) continue;
    CFBooleanRef chg=(CFBooleanRef)CFDictionaryGetValue(d,kCharging);
    if(chg && CFBooleanGetValue(chg)) charging=YES;
    CFStringRef state=(CFStringRef)CFDictionaryGetValue(d,kState);
    if(state && CFEqual(state,kAC)) charging=YES;
    break; /* 只取第一个电源源（电池），与竞品 DuoBar 一致 */
   }
   CFRelease(list);
  }
  CFRelease(blob);
 }
 if(kCharging) CFRelease(kCharging);
 if(kState) CFRelease(kState);
 if(kAC) CFRelease(kAC);
 return charging;
}

static BOOL JBIsCharging(UIView *host) {
 for(NSString *name in @[JBStr("isCharging"),JBStr("charging"),JBStr("batteryCharging")]) {
  long long value=0;
  if(JBScalarGetter(host,NSSelectorFromString(name),&value)) return value!=0;
 }
 long long state=0;
 if(JBScalarGetter(host,JBSel("chargingState"),&state)) return state>=1;
 if(JBScalarGetter(host,JBSel("batteryState"),&state))
  return state==UIDeviceBatteryStateCharging || state==UIDeviceBatteryStateFull;
 /* 1.0.43#38：host 无充电 getter 时用 IOKit 电源源兜底（纯 C，SB 安全）。
  * 不再开 UIDevice.batteryMonitoringEnabled——它在 SpringBoard 会 re-enter
  * SBBacklightController 引发间歇注销（竞品 DuoBar 已踩坑并改用 IOKit）。 */
 return JBIOIsCharging();
}
#include "JBTapTarget.inc"

static BOOL JBIsStatusBar(UIView *host) {
 UIView *p=host;
 for(unsigned i=0;p && i<12;i++,p=p.superview) {
  if([NSStringFromClass(p.class) rangeOfString:JBStr("StatusBar") options:NSCaseInsensitiveSearch].location!=NSNotFound) return YES;
 }
 return NO;
}
static void JBReveal(NSMutableDictionary *state) {
 if(!state || ![state[JBSuppressedKey] boolValue]) return;
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 ((CALayer *)state[JBContainerKey]).hidden=YES;
 NSMapTable *snapshots=state[JBSnapshotsKey];
 for(CALayer *layer in snapshots.keyEnumerator) {
  NSNumber *opacity=[snapshots objectForKey:layer];
  if(layer && opacity) layer.opacity=opacity.floatValue;
 }
 UIView *label=[(NSHashTable *)state[JBLabelKey] allObjects].firstObject;
 if(label) label.hidden=[state[JBLabelHiddenKey] boolValue];
 state[JBSuppressedKey]=@NO;
 [CATransaction commit];
}
static void JBStopPulse(NSMutableDictionary *state) {
 CALayer *container=state[JBContainerKey];
 [container removeAnimationForKey:JBPulseAnimationKey];
 container.transform=CATransform3DIdentity;
 [(CALayer *)state[JBBarKey] removeAnimationForKey:JBShineAnimationKey];
 state[JBPulseKey]=@NO;
}
/* The advance/retreat animation is only for charging; whenever the icon leaves
 * that state the animation is torn down so the battery sits perfectly still. */
static void JBSetPulse(NSMutableDictionary *state,BOOL charging) {
 if(charging) return;
 JBStopPulse(state);
}
static void JBRestore(UIView *host) {
 JBKeysInit();
 if(!JBContainerKey) JBKeysInit();
 NSMutableDictionary *state=objc_getAssociatedObject(host,&JBStateKey);
 if(!state) return;
 JBStopPulse(state);
 JBReveal(state);
 id pinLayer=JBObjectGetter(host,JBStr("pinLayer"));
 if([pinLayer isKindOfClass:CALayer.class]) ((CALayer *)pinLayer).hidden=NO;
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 [((CALayer *)state[JBContainerKey]) removeFromSuperlayer];
 [CATransaction commit];
 objc_setAssociatedObject(host,&JBStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static BOOL JBBeginNative(UIView *host) {
 if(!NSThread.isMainThread) return NO;
 NSUInteger depth=[(NSNumber *)objc_getAssociatedObject(host,&JBCallKey) unsignedIntegerValue];
 [JBHosts addObject:host];
 if(depth==0) JBReveal(objc_getAssociatedObject(host,&JBStateKey));
 objc_setAssociatedObject(host,&JBCallKey,@(depth+1),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 return YES;
}
/* Digits are rendered into a 1:1 device-pixel bitmap instead of using
 * CATextLayer: that removes the layer's own rescaling / advance quantisation,
 * which is what made 5-9pt text look grey on device. The "%" is drawn at 62%
 * of the digit size so the three-digit string can still be larger. */
static UIFont *JBPercentFont(double size)
{
 if(JBFontSystem) return [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
 UIFont *f=[UIFont fontWithName:JBStr("HelveticaNeue-CondensedBlack") size:size];
 if(!f) f=[UIFont fontWithName:JBStr("HelveticaNeue-CondensedBold") size:size];
 if(!f) f=[UIFont boldSystemFontOfSize:size];
 return f;
}
static CGImageRef JBCreatePercentImage(int percent,UIColor *color,double availPt,double capLimitPt,double markLift,
                                       double splitFromCenter,UIColor *color2,double *outW,double *outH)
{
 NSString *digits=[NSString stringWithFormat:JBStr("%d"),percent];
 NSString *mark=JBStr("%");
 double size=capLimitPt;
 for(int pass=0;pass<6;pass++) {
  UIFont *big=JBPercentFont(size);
  UIFont *small=JBPercentFont(size*0.62);
  NSDictionary *ad=nil,*ap=nil;
  if(JBDigitStroke) {
   /* 同一颜色极细描边：低电量淡色轨道上数字不再发飘，字形也显得更实 */
   ad=[NSDictionary dictionaryWithObjectsAndKeys:big,NSFontAttributeName,color,NSForegroundColorAttributeName,
       color,NSStrokeColorAttributeName,[NSNumber numberWithDouble:-4.0],NSStrokeWidthAttributeName,nil];
   ap=[NSDictionary dictionaryWithObjectsAndKeys:small,NSFontAttributeName,color,NSForegroundColorAttributeName,
       color,NSStrokeColorAttributeName,[NSNumber numberWithDouble:-4.0],NSStrokeWidthAttributeName,nil];
  } else {
   ad=[NSDictionary dictionaryWithObjectsAndKeys:big,NSFontAttributeName,color,NSForegroundColorAttributeName,nil];
   ap=[NSDictionary dictionaryWithObjectsAndKeys:small,NSFontAttributeName,color,NSForegroundColorAttributeName,nil];
  }
  NSDictionary *ad2=nil,*ap2=nil;
  if(color2) {
   if(JBDigitStroke) {
    ad2=[NSDictionary dictionaryWithObjectsAndKeys:big,NSFontAttributeName,color2,NSForegroundColorAttributeName,
        color2,NSStrokeColorAttributeName,[NSNumber numberWithDouble:-4.0],NSStrokeWidthAttributeName,nil];
    ap2=[NSDictionary dictionaryWithObjectsAndKeys:small,NSFontAttributeName,color2,NSForegroundColorAttributeName,
        color2,NSStrokeColorAttributeName,[NSNumber numberWithDouble:-4.0],NSStrokeWidthAttributeName,nil];
   } else {
    ad2=[NSDictionary dictionaryWithObjectsAndKeys:big,NSFontAttributeName,color2,NSForegroundColorAttributeName,nil];
    ap2=[NSDictionary dictionaryWithObjectsAndKeys:small,NSFontAttributeName,color2,NSForegroundColorAttributeName,nil];
   }
  }
  CGSize dw=[digits sizeWithAttributes:ad],pw=[mark sizeWithAttributes:ap];
  double total=dw.width+pw.width;
  if(total>availPt&&total>0.1) {size*=availPt/total;continue;}
  double sc=JBPixelScale();
  double capH=big.capHeight;
  double wPx=ceil(total*sc),hPx=ceil((capH+0.6)*sc);
  if(wPx<2||hPx<2) return NULL;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(wPx/sc,hPx/sc),NO,sc);
  double hPt=hPx/sc;
  double inkTop=(hPt-capH)*0.5;
  double baseline=inkTop+capH;
  if(ad2) {
   /* 分段双色：已填充段一个色，空槽段另一个色，边界跟着填充线走 */
   double wPt=wPx/sc;
   double cx=wPt*0.5+splitFromCenter;
   if(cx<0.0) cx=0.0;
   if(cx>wPt) cx=wPt;
   CGContextRef ctx=UIGraphicsGetCurrentContext();
   if(ctx&&cx>0.0) {
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx,CGRectMake(0,0,cx,hPt));
    [digits drawAtPoint:CGPointMake(0,baseline-big.ascender) withAttributes:ad];
    [mark drawAtPoint:CGPointMake(dw.width,baseline-small.ascender-markLift) withAttributes:ap];
    CGContextRestoreGState(ctx);
   }
   if(ctx&&cx<wPt) {
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx,CGRectMake(cx,0,wPt-cx,hPt));
    [digits drawAtPoint:CGPointMake(0,baseline-big.ascender) withAttributes:ad2];
    [mark drawAtPoint:CGPointMake(dw.width,baseline-small.ascender-markLift) withAttributes:ap2];
    CGContextRestoreGState(ctx);
   }
  } else {
   [digits drawAtPoint:CGPointMake(0,baseline-big.ascender) withAttributes:ad];
   [mark drawAtPoint:CGPointMake(dw.width,baseline-small.ascender-markLift) withAttributes:ap];
  }
  UIImage *image=UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  if(!image.CGImage) return NULL;
  *outW=wPx/sc;*outH=hPt;
  return CGImageRetain(image.CGImage);
 }
 return NULL;
}
/* 1.0.31 液体水位：以波浪线为上边界的矩形路径，宽两屏多，供横向循环平移 */
static double JBWaterPeriod=0.0;
static char JBWaterClipKey;
static CGPathRef JBCreateWaterPath(CGRect bounds,double topY,double amplitude) CF_RETURNS_RETAINED;
static CGPathRef JBCreateWaterPath(CGRect bounds,double topY,double amplitude) {
 double w=bounds.size.width,h=bounds.size.height;
 double period=w*0.55;
 if(period<2.0) period=2.0;
 JBWaterPeriod=period;
 double step=period/16.0;
 int n=(int)ceil((w*2.0+period)/step);
 CGMutablePathRef path=CGPathCreateMutable();
 CGPathMoveToPoint(path,NULL,0,h);
 CGPathAddLineToPoint(path,NULL,0,topY);
 for(int i=1;i<=n;i++) {
  double x=i*step;
  double y=topY+amplitude*sin((2.0*M_PI*x)/period);
  CGPathAddLineToPoint(path,NULL,x,y);
 }
 CGPathAddLineToPoint(path,NULL,(double)n*step,h);
 CGPathCloseSubpath(path);
 return path;
}
/* 1.0.31 转圈：3D 翻面绕竖轴（占位不变），平面自转绕屏幕法线 */
static void JBApplySpin(CALayer *container,int percent,BOOL charging) {
 CALayer *spin=objc_getAssociatedObject(container,&JBSpinKey);
 if(!spin) return;
 BOOL want=NO,once=NO;
 if(JBSpinWhen==0) want=YES;
 else if(JBSpinWhen==1) want=charging;
 else if(JBSpinWhen==2) want=(percent>=0&&percent<=20);
 else if(JBSpinWhen==3) {want=(charging&&percent>=100); once=YES;}
 else if(JBSpinWhen==4) want=NO;
 NSString *key=JBStr("jiboSpin");
 if(!want||JBSpinSeconds<0.2) {
  if([spin animationForKey:key]) [spin removeAnimationForKey:key];
  return;
 }
 NSString *kpath=JBStr(JBSpinAxis==0?"transform.rotation.y":"transform.rotation.z");
 CABasicAnimation *cur=(CABasicAnimation *)[spin animationForKey:key];
 if(cur&&[cur isKindOfClass:[CABasicAnimation class]]&&[cur.keyPath isEqual:kpath]&&
    fabs(cur.duration-JBSpinSeconds)<0.001&&(once?(cur.repeatCount==1.0f):(cur.repeatCount>1e30f)))
  return;
 [spin removeAnimationForKey:key];
 CABasicAnimation *spinAnim=[CABasicAnimation animationWithKeyPath:kpath];
 spinAnim.fromValue=@0.0;
 spinAnim.toValue=@(2.0*M_PI);
 spinAnim.duration=JBSpinSeconds;
 spinAnim.repeatCount=once?1.0f:HUGE_VALF;
 spinAnim.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
 [spin addAnimation:spinAnim forKey:key];
}
static CGPathRef JBCreatePath(JBIconGeometry geometry,int shape) CF_RETURNS_RETAINED;
static CGPathRef JBCreatePath(JBIconGeometry g,int shape) {
 CGMutablePathRef path=CGPathCreateMutable();
 size_t stepCount=0;
 const JBPathStep *steps=JBIconShapeSteps(shape,&stepCount);
 for(size_t i=0;i<stepCount;i++) {
  JBPathStep s=steps[i];
  switch(s.op) {
   case 'M':CGPathMoveToPoint(path,NULL,s.p[0],s.p[1]);break;
   case 'L':CGPathAddLineToPoint(path,NULL,s.p[0],s.p[1]);break;
   case 'C':CGPathAddCurveToPoint(path,NULL,s.p[0],s.p[1],s.p[2],s.p[3],s.p[4],s.p[5]);break;
   default:CGPathCloseSubpath(path);break;
  }
 }
 CGAffineTransform transform=CGAffineTransformMake(g.scale,0,0,g.scale,g.x,g.y);
 CGPathRef transformed=CGPathCreateCopyByTransformingPath(path,&transform);
 CGPathRelease(path); return transformed;
}
static CGPathRef JBCreateFillPath(JBIconGeometry g,int shape) CF_RETURNS_RETAINED;
static CGPathRef JBCreateFillPath(JBIconGeometry g,int shape) {
 CGMutablePathRef path=CGPathCreateMutable();
 size_t stepCount=0;
 const JBPathStep *steps=JBIconShapeFillSteps(shape,&stepCount);
 for(size_t i=0;i<stepCount;i++) {
  JBPathStep st=steps[i];
  switch(st.op) {
   case 'M':CGPathMoveToPoint(path,NULL,st.p[0],st.p[1]);break;
   case 'L':CGPathAddLineToPoint(path,NULL,st.p[0],st.p[1]);break;
   case 'C':CGPathAddCurveToPoint(path,NULL,st.p[0],st.p[1],st.p[2],st.p[3],st.p[4],st.p[5]);break;
   default:CGPathCloseSubpath(path);break;
  }
 }
 CGAffineTransform transform=CGAffineTransformMake(g.scale,0,0,g.scale,g.x,g.y);
 CGPathRef transformed=CGPathCreateCopyByTransformingPath(path,&transform);
 CGPathRelease(path); return transformed;
}
static CGPathRef JBCreateBoltPath(JBIconGeometry g,int shape) CF_RETURNS_RETAINED;
static CGPathRef JBCreateBoltPath(JBIconGeometry g,int shape) {
 CGMutablePathRef path=CGPathCreateMutable();
 /* 0.4.2: sit the bolt at the left end of the bar, ahead of the percentage. */
 CGPoint points[]={{13.01,6.20},{10.69,10.0},{12.32,10.0},{11.00,13.80},{13.71,9.38},{12.08,9.38}};
 CGPathMoveToPoint(path,NULL,points[0].x,points[0].y);
 for(unsigned i=1;i<sizeof(points)/sizeof(points[0]);i++) CGPathAddLineToPoint(path,NULL,points[i].x,points[i].y);
 CGPathCloseSubpath(path);
 CGAffineTransform transform=CGAffineTransformMake(g.scale,0,0,g.scale,g.x,g.y);
 if(JBIconShapeIsGun(shape)) {
  /* 装备形状机匣只有 4 单位高：闪电缩到 0.62 并挪到数字左侧，避免压住数字 */
  CGAffineTransform t1=CGAffineTransformMakeTranslation(-12.19,-10.0);
  CGAffineTransform sc=CGAffineTransformMakeScale(0.62,0.62);
  CGAffineTransform t2=CGAffineTransformMakeTranslation(JBIconTextCenterX(shape)-3.2,
                                                        JBIconTextCenterY(shape));
  CGAffineTransform extra=CGAffineTransformConcat(CGAffineTransformConcat(t1,sc),t2);
  transform=CGAffineTransformConcat(extra,transform);
 }
 CGPathRef transformed=CGPathCreateCopyByTransformingPath(path,&transform);
 CGPathRelease(path); return transformed;
}
static CGPathRef JBCreateFacePath(JBIconGeometry g,int shape) CF_RETURNS_RETAINED;
static CGPathRef JBCreateFacePath(JBIconGeometry g,int shape) {
 size_t count=0;
 const JBPathStep *steps=JBIconShapeFaceSteps(shape,&count);
 if(!steps||count==0) return NULL;
 CGMutablePathRef path=CGPathCreateMutable();
 for(size_t i=0;i<count;i++) {
  const JBPathStep *st=&steps[i];
  switch(st->op) {
   case 'M': CGPathMoveToPoint(path,NULL,st->p[0],st->p[1]); break;
   case 'L': CGPathAddLineToPoint(path,NULL,st->p[0],st->p[1]); break;
   case 'C': CGPathAddCurveToPoint(path,NULL,st->p[0],st->p[1],st->p[2],st->p[3],st->p[4],st->p[5]); break;
   case 'Z': CGPathCloseSubpath(path); break;
   default: break;
  }
 }
 CGAffineTransform transform=CGAffineTransformMake(g.scale,0,0,g.scale,g.x,g.y);
 CGPathRef transformed=CGPathCreateCopyByTransformingPath(path,&transform);
 CGPathRelease(path);
 return transformed;
}
static NSArray<CALayer *> *JBOriginalLayers(UIView *host) {
 NSMutableArray *layers=[NSMutableArray array];
 for(NSString *key in @[JBStr("bodyLayer"),JBStr("fillLayer"),JBStr("pinLayer"),JBStr("boltLayer"),JBStr("boltMaskLayer")]) {
  id layer=JBObjectGetter(host,key);
  if([layer isKindOfClass:CALayer.class] && ![layers containsObject:layer]) [layers addObject:layer];
 }
 /* Require the three essential, known layers. Unknown implementations stay native. */
 for(NSString *key in @[JBStr("bodyLayer"),JBStr("fillLayer"),JBStr("pinLayer")])
  if(![JBObjectGetter(host,key) isKindOfClass:CALayer.class]) return nil;
 return layers;
}
static int JBOutlineForUIColor(UIColor *color,UITraitCollection *traits) {
 if(![color isKindOfClass:UIColor.class]) return -1;
 UIColor *resolved=[color resolvedColorWithTraitCollection:traits];
 CGFloat r=0,g=0,b=0,a=0,w=0;
 if([resolved getRed:&r green:&g blue:&b alpha:&a]) return JBIconOutlineForRGB(r,g,b,a);
 if([resolved getWhite:&w alpha:&a]) return JBIconOutlineForRGB(w,w,w,a);
 return -1;
}
static BOOL JBUseDarkOutline(UIView *host) {
 UITraitCollection *traits=host.traitCollection;
 for(NSString *name in @[JBStr("bodyColor"),JBStr("foregroundColor")]) {
  int choice=JBOutlineForUIColor(JBObjectGetter(host,name),traits);
  if(choice>=0) return choice==1;
 }
 id body=JBObjectGetter(host,JBStr("bodyLayer"));
 if([body isKindOfClass:CAShapeLayer.class]) {
  CAShapeLayer *shape=body;
  CGColorRef colors[]={shape.strokeColor,shape.fillColor};
  for(unsigned i=0;i<2;i++) if(colors[i]) {
   int choice=JBOutlineForUIColor([UIColor colorWithCGColor:colors[i]],traits);
   if(choice>=0) return choice==1;
  }
 }
 int choice=JBOutlineForUIColor(host.tintColor,traits);
 if(choice<0) choice=JBOutlineForUIColor(UIColor.labelColor,traits);
 return choice==1;
}
static void JBApplyRetainedAdapter(void *context);
static void JBApply(UIView *host) {
 if(![NSThread isMainThread]) return;
 JBKeysInit();
 [JBHosts addObject:host];
 JBDuoOnBatteryLayout(host);
 if([(NSNumber *)objc_getAssociatedObject(host,&JBCallKey) unsignedIntegerValue]) return;
 NSString *logName=NSStringFromClass(host.class);
 if(JBShouldLog([JBStr("enter/") stringByAppendingString:logName],6))
  JBLog("apply %s enabled=%d window=%d statusbar=%d",object_getClassName(host),JBEnabled,host.window!=nil,JBIsStatusBar(host));
 if(!JBEnabled || !host.window || !JBIsStatusBar(host)) {JBRestore(host);return;}
 if(!JBSignature(host.class,JBSel("chargePercent"),"d",NULL)) {JBRestore(host);return;}
 double level=((double(*)(id,SEL))objc_msgSend)(host,JBSel("chargePercent"));
 double hostW=CGRectGetWidth(host.bounds),hostH=CGRectGetHeight(host.bounds);
 double padX=hostW*0.055,padY=hostH*0.09;
 JBIconGeometry g=JBIconCalculateShape(hostW+padX*2.0,hostH+padY*2.0,level,JBShape);
 NSArray<CALayer *> *layers=JBOriginalLayers(host);
 if(!g.valid || !layers.count) {
  /* 1.0.41 充电百分比偶发消失修复：走到这里说明 host 已在窗口且是状态栏（L602 已挡掉
   * 禁用/离窗/非状态栏），bounds=0 或几何无效通常是充电切换、布局动画的瞬时状态。
   * 旧逻辑立即 JBRestore 移除 container 并清空 state，若之后没有 layout/charge/window
   * 事件再触发一次"有效"JBApply，自定义百分比就一直缺失（即"充电时有时候没了"）。
   * 改为保留已挂载的 container/state，仅跳过本次更新；并对"曾成功绘制"的 host 安排
   * 最多 3 次延迟重试（0.6s 起），系统不再发事件时也能自愈。 */
  NSMutableDictionary *holdState=objc_getAssociatedObject(host,&JBStateKey);
  NSInteger retryN=[(NSNumber *)objc_getAssociatedObject(host,&JBRetryKey) integerValue];
  if(JBShouldLog([JBStr("hold/") stringByAppendingString:logName],12))
   JBLog("apply %s level=%.2f pct=%d valid=%d layers=%lu bounds=%.1fx%.1f win=%d hold=%d retry=%ld",
    object_getClassName(host),level,JBIconPercent(level),g.valid,(unsigned long)layers.count,
    CGRectGetWidth(host.bounds),CGRectGetHeight(host.bounds),host.window!=nil,
    holdState!=nil,(long)retryN);
  if(holdState && retryN<3) {
   objc_setAssociatedObject(host,&JBRetryKey,@(retryN+1),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.6*NSEC_PER_SEC)),
    dispatch_get_main_queue(),(void *)CFBridgingRetain(host),JBApplyRetainedAdapter);
  }
  return;
 }
 if(JBShouldLog([JBStr("ok/") stringByAppendingString:logName],4))
  JBLog("apply %s level=%.2f valid=%d layers=%lu bounds=%.1fx%.1f -> draw",object_getClassName(host),level,g.valid,(unsigned long)layers.count,CGRectGetWidth(host.bounds),CGRectGetHeight(host.bounds));
 NSMutableDictionary *state=objc_getAssociatedObject(host,&JBStateKey);
 if(!state) {
  state=[NSMutableDictionary dictionary];
  state[JBSnapshotsKey]=[NSMapTable weakToStrongObjectsMapTable];
  state[JBLabelKey]=[NSHashTable weakObjectsHashTable];
  CALayer *container=[CALayer layer]; container.name=JBStr("JiboBatteryIcon");
  CALayer *scaleLayer=[CALayer layer]; scaleLayer.name=JBStr("JiboBatteryScale");
  CALayer *spin=[CALayer layer]; spin.name=JBStr("JiboBatterySpin");
  [container addSublayer:scaleLayer];
  [scaleLayer addSublayer:spin];
  CATransform3D persp=CATransform3DIdentity; persp.m34=-1.0/520.0;
  container.sublayerTransform=persp;
  objc_setAssociatedObject(container,&JBScaleKey,scaleLayer,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  objc_setAssociatedObject(container,&JBSpinKey,spin,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  CAShapeLayer *fill=[CAShapeLayer layer],*outline=[CAShapeLayer layer];
  CALayer *clip=[CALayer layer]; clip.backgroundColor=UIColor.blackColor.CGColor;
  fill.mask=clip;
  CAShapeLayer *slot=[CAShapeLayer layer];
  slot.name=JBStr("JiboBatterySlot");
  slot.fillColor=[UIColor colorWithRed:0.420 green:0.478 blue:0.600 alpha:1].CGColor;
  [spin addSublayer:slot];
  [spin addSublayer:fill];
  CAShapeLayer *face=[CAShapeLayer layer];
  face.name=JBStr("JiboBatteryFace");
  [spin addSublayer:face];
  [spin addSublayer:outline];
  state[JBSlotKey]=slot; state[JBFaceKey]=face;
  state[JBContainerKey]=container; state[JBFillKey]=fill;
  state[JBOutlineKey]=outline; state[JBClipKey]=clip;
  CAShapeLayer *shadeMask=[CAShapeLayer layer];
  shadeMask.fillColor=UIColor.blackColor.CGColor; shadeMask.strokeColor=NULL;
  CAGradientLayer *shade=[CAGradientLayer layer];
  shade.name=JBStr("JiboBatteryShade");
  shade.colors=[NSArray arrayWithObjects:(id)[UIColor colorWithWhite:1.0 alpha:0.30].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:0.17].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:0.33].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:0.02].CGColor,
                (id)[UIColor colorWithWhite:0.0 alpha:0.13].CGColor,nil];
  shade.locations=[NSArray arrayWithObjects:@0.0,@0.27,@0.305,@0.46,@1.0,nil];
  shade.startPoint=CGPointMake(0.5,0.0); shade.endPoint=CGPointMake(0.5,1.0);
  shade.mask=shadeMask;
  [fill addSublayer:shade];
  state[JBShadeKey]=shade; state[JBShadeMaskKey]=shadeMask;

  CAShapeLayer *waterClip=[CAShapeLayer layer];
  waterClip.backgroundColor=NULL; waterClip.fillColor=UIColor.blackColor.CGColor;
  objc_setAssociatedObject(container,&JBWaterClipKey,waterClip,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  CAShapeLayer *glow=[CAShapeLayer layer];
  glow.name=JBStr("JiboBatteryGlow");
  glow.zPosition=1;glow.fillColor=UIColor.whiteColor.CGColor;
  glow.strokeColor=NULL;glow.opacity=0.0;
  [spin addSublayer:glow]; state[JBGlowKey]=glow;
  CALayer *text=[CALayer layer];
  text.name=JBStr("JiboBatteryPercent");
  text.contentsScale=JBPixelScale();
  text.contentsGravity=JBStr("center");
  text.zPosition=6;
  CAShapeLayer *boltLayer=[CAShapeLayer layer];
  boltLayer.name=JBStr("JiboBatteryBoltShape");
  boltLayer.zPosition=5;
  [spin addSublayer:boltLayer]; state[JBBoltKey]=boltLayer;
  [spin addSublayer:text]; state[JBTextKey]=text;
  [host.layer addSublayer:container];
  objc_setAssociatedObject(host,&JBStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 JBReveal(state);
 CALayer *container=state[JBContainerKey];
 /* 挂载自愈：App 切换 / 系统重建子 layer 后 container 可能被移出 host.layer。 */
 if(container && container.superlayer!=host.layer) [host.layer addSublayer:container];
 CAShapeLayer *fill=state[JBFillKey],*outline=state[JBOutlineKey];
 CALayer *clip=state[JBClipKey];
 NSMapTable *snapshots=state[JBSnapshotsKey]; [snapshots removeAllObjects];
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 for(CALayer *layer in layers) { [snapshots setObject:@(layer.opacity) forKey:layer]; layer.opacity=0; }
 UIView *label=JBObjectGetter(host,JBStr("percentageLabel"));
 NSHashTable *labels=state[JBLabelKey]; [labels removeAllObjects];
 if([label isKindOfClass:UIView.class]) {
  [labels addObject:label];
  if(!state[JBLabelHiddenKey]) state[JBLabelHiddenKey]=@(label.hidden);
  label.hidden=YES;
 }
 state[JBSuppressedKey]=@YES; container.hidden=NO;
 objc_setAssociatedObject(host,&JBRetryKey,@(0),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 double sc=JBPixelScale();
 container.frame=CGRectMake(JBSnap(-padX+JBBatOffX,sc),JBSnap(-padY+JBBatOffY,sc),JBSnap(hostW+padX*2.0,sc),JBSnap(hostH+padY*2.0,sc));
 container.zPosition=10;
 CALayer *scaleLayer=objc_getAssociatedObject(container,&JBScaleKey);
 if(scaleLayer) {
  scaleLayer.bounds=container.bounds;
  scaleLayer.position=CGPointMake(CGRectGetMidX(container.bounds),CGRectGetMidY(container.bounds));
  CGFloat bs=(CGFloat)JBBatteryScale;
  if(!(bs>0.0)||!isfinite((double)bs)) bs=1.0;
  if(bs<0.5) bs=0.5;
  if(bs>1.3) bs=1.3;
  scaleLayer.transform=CATransform3DMakeScale(bs,bs,1.0);
 }
 CALayer *spinLayer=objc_getAssociatedObject(container,&JBSpinKey);
 if(spinLayer) spinLayer.frame=container.bounds;
 fill.frame=container.bounds; outline.frame=container.bounds;
 CGPathRef path=JBCreatePath(g,JBShape);
 CGPathRef fillPath=JBCreateFillPath(g,JBShape);
 fill.path=fillPath; outline.path=path;
 CAGradientLayer *shade=state[JBShadeKey];
 CAShapeLayer *shadeMask=state[JBShadeMaskKey];
 if(shade) {
  shade.frame=fill.bounds;
  shade.hidden=!JBGlossOn;
  if(shadeMask) {shadeMask.frame=fill.bounds; shadeMask.path=path;}
 }
 CAShapeLayer *glow=state[JBGlowKey];
 glow.path=path; glow.frame=container.bounds;
 CGPathRelease(path);
 if(fillPath) CGPathRelease(fillPath);
 int percent0=JBIconPercent(level);
 JBColor fillColor=(JBLowColor&&percent0>=0&&percent0<=20)?JBColorLow():JBThemeFill();
 /* 曜石黑这种深底：高光整块压到 ~44%，否则白高光把黑洗成灰、糊成一团 */
 if(shade) {
  double luma0=0.299*fillColor.r+0.587*fillColor.g+0.114*fillColor.b;
  shade.opacity=(luma0<0.30)?(float)(0.30+0.70*luma0/0.30):1.0f;
 }
 fill.fillColor=[UIColor colorWithRed:fillColor.r green:fillColor.g blue:fillColor.b alpha:1].CGColor;
 outline.fillColor=UIColor.clearColor.CGColor;
 outline.strokeColor=[UIColor colorWithWhite:JBUseDarkOutline(host)?0.08:0.97 alpha:1].CGColor;
 double sc2=JBPixelScale();
 double strokeBase=(JBStroke==0)?0.85:((JBStroke==2)?1.30:1.05);
 outline.lineWidth=JBSnap(strokeBase*g.scale,sc2);
 if(outline.lineWidth<1.0/sc2) outline.lineWidth=1.0/sc2;
 outline.lineJoin=kCALineJoinRound;
 CAShapeLayer *waterClip=objc_getAssociatedObject(container,&JBWaterClipKey);
 double containerH=CGRectGetHeight(container.bounds);
 if(JBWaterFill&&waterClip) {
  fill.mask=waterClip;
  waterClip.frame=container.bounds;
  if(level<=0.0) {waterClip.path=NULL;}
  else {
   double topY=containerH*(1.0-level);
   CGPathRef wp=JBCreateWaterPath(container.bounds,topY,1.15);
   waterClip.path=wp; CGPathRelease(wp);
   NSString *rippleKey=JBStr("jiboWaterRipple");
   if(![waterClip animationForKey:rippleKey]) {
    CABasicAnimation *ripple=[CABasicAnimation animationWithKeyPath:JBStr("transform.translation.x")];
    ripple.fromValue=@0.0; ripple.toValue=@(-JBWaterPeriod);
    ripple.duration=2.6/JBSpeed; ripple.repeatCount=HUGE_VALF;
    ripple.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [waterClip addAnimation:ripple forKey:rippleKey];
   }
  }
 } else {
  fill.mask=clip;
  clip.frame=CGRectMake(0,0,g.x+g.fillWidth*g.scale,containerH);
  if(level==0) clip.frame=CGRectZero;
 }
 /* Non-charging: digits own the whole bar. Charging: bolt + digits, with the
  * bolt breathing and the whole icon advancing / retreating. */
 CGColorRef ink=[UIColor colorWithWhite:JBInkWhite(JBUseDarkOutline(host)) alpha:1].CGColor;
 CGPathRef bodyPath=JBCreatePath(g,JBShape);
 BOOL cute=JBIconShapeIsCute(JBShape);
 id pinLayer=JBObjectGetter(host,JBStr("pinLayer"));
 if([pinLayer isKindOfClass:CALayer.class]) ((CALayer *)pinLayer).hidden=cute;
 CAShapeLayer *slot=state[JBSlotKey];
 CAShapeLayer *face=state[JBFaceKey];
 if(slot){ slot.path=bodyPath; slot.hidden=!cute; }
 if(face){
  CGPathRef facePath=JBCreateFacePath(g,JBShape);
  face.path=facePath;
  if(facePath) CGPathRelease(facePath);
  face.hidden=!cute;
  if(cute){
   BOOL faceDark=JBUseDarkOutline(host);
   UIColor *faceColor=JBIconShapeFaceFixedDark(JBShape)
     ? [UIColor colorWithWhite:0.08 alpha:1]
     : [UIColor colorWithWhite:JBInkWhite(faceDark) alpha:1];
   face.fillColor=faceColor.CGColor;
  }
 }
 CGPathRef boltPath=JBCreateBoltPath(g,JBShape);
 CAShapeLayer *bolt=state[JBBoltKey];
 bolt.frame=container.bounds;bolt.path=boltPath;bolt.fillColor=ink;bolt.strokeColor=NULL;
 CGPathRelease(boltPath);
 int percent=JBIconPercent(level);
 BOOL charging=JBIsCharging(host)!=0;
 bolt.hidden=cute||!charging;
 JBApplySpin(container,percent,charging);
 if(charging&&JBChargeAnim) {
  double boltDuration=0.78/JBSpeed;
  CAAnimation *curBreath=[bolt animationForKey:JBBoltAnimationKey];
  if(!curBreath||fabs(curBreath.duration-boltDuration)>0.0005) {
   [bolt removeAnimationForKey:JBBoltAnimationKey];
   CABasicAnimation *breath=[CABasicAnimation animationWithKeyPath:JBStr("opacity")];
   breath.fromValue=@1.0;breath.toValue=@0.42;
   breath.duration=boltDuration;breath.autoreverses=YES;breath.repeatCount=HUGE_VALF;
   breath.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
   [bolt addAnimation:breath forKey:JBBoltAnimationKey];
  }
  double shakeDuration=0.42/JBSpeed;
  CAAnimation *curShake=[container animationForKey:JBPulseAnimationKey];
  if(!curShake||fabs(curShake.duration-shakeDuration)>0.0005) {
   [container removeAnimationForKey:JBPulseAnimationKey];
   CAKeyframeAnimation *advance=[CAKeyframeAnimation animationWithKeyPath:JBStr("transform.translation.x")];
   advance.values=@[@(-3.0*g.scale),@(3.0*g.scale)];
   advance.keyTimes=@[@0.0,@1.0];
   advance.duration=shakeDuration;advance.autoreverses=YES;advance.repeatCount=HUGE_VALF;
   advance.removedOnCompletion=YES;
   advance.timingFunctions=@[[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
                             [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
   [container addAnimation:advance forKey:JBPulseAnimationKey];
  }
 } else if(charging) {
  [bolt removeAnimationForKey:JBBoltAnimationKey];
  [container removeAnimationForKey:JBPulseAnimationKey];
  container.transform=CATransform3DIdentity;
 } else {
  [bolt removeAnimationForKey:JBBoltAnimationKey];
  [container removeAnimationForKey:JBPulseAnimationKey];
  container.transform=CATransform3DIdentity;
 }
 /* 1.0.16 呼吸光：充电时整条电量跟着闪电一起明暗 */
 BOOL breathOn=(charging&&JBChargeAnim&&JBChargeBreath&&JBIconShouldPulse(level,1));
 if(breathOn) {
  double breathDuration=0.78/JBSpeed;
  CAAnimation *curBreath=[fill animationForKey:JBBreathAnimationKey];
  if(!curBreath||fabs(curBreath.duration-breathDuration)>0.0005) {
   [fill removeAnimationForKey:JBBreathAnimationKey];
   CABasicAnimation *breath=[CABasicAnimation animationWithKeyPath:JBStr("opacity")];
   breath.fromValue=@1.0;breath.toValue=@0.80;
   breath.duration=breathDuration;breath.autoreverses=YES;breath.repeatCount=HUGE_VALF;
   breath.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
   [fill addAnimation:breath forKey:JBBreathAnimationKey];
  }
 } else if([fill animationForKey:JBBreathAnimationKey]) {
  [fill removeAnimationForKey:JBBreathAnimationKey];fill.opacity=1.0;
 }
 /* 低电量轻闪：<=10% 且没在充电时整颗图标慢慢呼吸一次，提醒该充电了 */
 BOOL blinkOn=(JBLowColor&&!charging&&percent>=0&&percent<=10);
 if(blinkOn) {
  if(![container animationForKey:JBBlinkAnimationKey]) {
   CABasicAnimation *blink=[CABasicAnimation animationWithKeyPath:JBStr("opacity")];
   blink.fromValue=@1.0;blink.toValue=@0.50;blink.duration=1.15;
   blink.autoreverses=YES;blink.repeatCount=HUGE_VALF;
   blink.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
   [container addAnimation:blink forKey:JBBlinkAnimationKey];
  }
 } else if([container animationForKey:JBBlinkAnimationKey]) {
  [container removeAnimationForKey:JBBlinkAnimationKey];container.opacity=1.0;
 }
 /* 满电高光：第一次冲到 100% 时打一次白光，之后回到 100% 以下再重新武装 */
 CAShapeLayer *glowLayer=state[JBGlowKey];
 if(percent>=100&&JBFullGlow) {
  if(glowLayer&&![state[JBGlowDoneKey] boolValue]) {
   CAKeyframeAnimation *flash=[CAKeyframeAnimation animationWithKeyPath:JBStr("opacity")];
   flash.values=@[@0.0,@0.92,@0.0];
   flash.keyTimes=@[@0.0,@0.30,@1.0];
   flash.duration=1.15;flash.repeatCount=1;flash.removedOnCompletion=YES;
   [glowLayer addAnimation:flash forKey:JBGlowAnimationKey];
   glowLayer.opacity=0.0;
   state[JBGlowDoneKey]=@YES;
  }
 } else state[JBGlowDoneKey]=@NO;
 CGPathRelease(bodyPath);
 CALayer *text=state[JBTextKey];
 if(text) {
  if(percent<0||!JBShowDigits||cute) {text.hidden=YES;}
  else {
   double availPt=JBIconTextAvailUnits(JBShape,charging?1:0)*g.scale*0.97;
   /* 1.0.41：充电让位 / 极小 host 时给位图一个最小可用宽度，避免字号被缩到
    * wPx<2 而返回 NULL，导致百分比图层无内容可显示。 */
   if(availPt<3.0) availPt=3.0;
   double capPt=JBFontCap*JBIconTextCapScale(JBShape);
   /* 充电时闪电占左侧：普通形状固定在 21.4，枪械形状跟着机匣中心右移一点 */
   double tx=JBIconTextCenterX(JBShape);
   if(charging) tx=JBIconShapeIsGun(JBShape)?tx+3.2:21.4;
   CGPoint textPos=CGPointMake(g.x+(tx+JBPercentDX)*g.scale,
                               g.y+(JBIconTextCenterY(JBShape)-JBPercentDY)*g.scale);
   /* 分段双色：填充线左侧一种墨色、右侧"抠空"一种；水位模式不做横向切分 */
   BOOL splitOn=!(JBWaterFill&&waterClip);
   double splitCenter=splitOn?(g.x+g.fillWidth*g.scale-textPos.x):0.0;
   double fillLuma=0.299*fillColor.r+0.587*fillColor.g+0.114*fillColor.b;
   BOOL cutInk=(fillLuma>0.55);
   int splitTag=(int)lround(splitCenter*4.0);
   int lookTag=JBShape*1000000+JBTheme*100000+(int)lround(capPt*100.0)*100+(JBDigitStroke?50:0)+(JBFontSystem?25:0)
              +(cutInk?7:0)+splitTag;
   int geomTag=(int)lround(g.scale*120.0)*10000000+lookTag;
   BOOL dark=JBUseDarkOutline(host);
   BOOL dirty=([state[JBPctCacheKey] intValue]!=percent)||([state[JBChargeCacheKey] boolValue]!=charging)
             ||([state[JBInkCacheKey] boolValue]!=dark)||([state[JBGeomCacheKey] intValue]!=geomTag)
             ||([state[JBSplitCacheKey] intValue]!=splitTag)
             ||fabs([state[JBFontCapCacheKey] doubleValue]-JBFontCap)>0.001;
   if(dirty||!text.contents) {
    UIColor *inkColor=[UIColor colorWithWhite:JBInkWhite(JBUseDarkOutline(host)) alpha:1];
    UIColor *cutColor=splitOn?[UIColor colorWithWhite:(cutInk?0.06:0.98) alpha:1]:nil;
    double iw=0,ih=0;
    CGImageRef cg=JBCreatePercentImage(percent,inkColor,availPt,capPt,0.8*g.scale,splitCenter,cutColor,&iw,&ih);
    if(cg) {
     text.contents=(__bridge id)cg;CGImageRelease(cg);
     text.contentsScale=JBPixelScale();
     text.bounds=CGRectMake(0,0,iw,ih);
     state[JBPctCacheKey]=@(percent);state[JBChargeCacheKey]=@(charging);
     state[JBInkCacheKey]=@(dark);state[JBGeomCacheKey]=@(geomTag);
     state[JBFontCapCacheKey]=@(JBFontCap);state[JBSplitCacheKey]=@(splitTag);
     if(charging && JBShouldLog([JBStr("digitchg/") stringByAppendingString:logName],30))
      JBLog("digit draw pct=%d chg=1 avail=%.2f cap=%.2f scale=%.2f pos=(%.1f,%.1f) w=%.1f h=%.1f",
       percent,availPt,capPt,g.scale,textPos.x,textPos.y,iw,ih);
    } else if(JBShouldLog([JBStr("digitnull/") stringByAppendingString:logName],20)) {
     JBLog("digit image NULL pct=%d chg=%d avail=%.2f cap=%.2f scale=%.2f shape=%d oldCG=%d",
      percent,(int)charging,availPt,capPt,g.scale,JBShape,text.contents!=NULL);
    }
   }
   double sc3=JBPixelScale();
   text.position=CGPointMake(JBSnap(textPos.x,sc3),JBSnap(textPos.y,sc3));
   /* 1.0.41：仅当从未成功生成位图（contents 为空）才隐藏；本次生成失败但旧图仍在时
    * 保留旧图，避免充电瞬间一次位图失败就把百分比永久藏掉。 */
   text.hidden=(text.contents==NULL);
  }
 }
 if(!JBChargeAnim||!JBIconShouldPulse(level,charging)) {[container removeAnimationForKey:JBPulseAnimationKey];container.transform=CATransform3DIdentity;}
 [CATransaction commit];
 JBSetPulse(state,JBIconShouldPulse(level,JBIsCharging(host)));
}
static void JBApplyRetainedAdapter(void *context) {
 UIView *host=(__bridge_transfer UIView *)context;
 if(host) JBApply(host);
}
static void JBUpdate(UIView *host) {
 if(NSThread.isMainThread) JBApply(host);
 else dispatch_async_f(dispatch_get_main_queue(),(void *)CFBridgingRetain(host),JBApplyRetainedAdapter);
}

/* Fixed per-class trampolines; originals are atomically visible before publication. */
typedef struct {Class cls; _Atomic(IMP) layout,charge,window,tint,traits;} JBHook;
static JBHook JBHooks[2];
static void JBEndNative(UIView *host,BOOL tracked,BOOL completed) {
 NSUInteger depth=[(NSNumber *)objc_getAssociatedObject(host,&JBCallKey) unsignedIntegerValue];
 if(tracked && depth) {
  depth--;
  if(depth) {objc_setAssociatedObject(host,&JBCallKey,@(depth),OBJC_ASSOCIATION_RETAIN_NONATOMIC);return;}
  objc_setAssociatedObject(host,&JBCallKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 if(completed) JBUpdate(host);
 else if(NSThread.isMainThread) JBRestore(host);
}
static void JBRunVoid(UIView *s,SEL c,_Atomic(IMP) *slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL))original)(s,c);completed=YES;}
 @finally {JBEndNative(s,tracked,completed);}
}
static void JBRunCharge(UIView *s,SEL c,double v,_Atomic(IMP) *slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL,double))original)(s,c,v);completed=YES;}
 @finally {JBEndNative(s,tracked,completed);}
}
static void JBLayout0(UIView *s,SEL c) {JBRunVoid(s,c,&JBHooks[0].layout);}
static void JBLayout1(UIView *s,SEL c) {JBRunVoid(s,c,&JBHooks[1].layout);}
static void JBCharge0(UIView *s,SEL c,double v) {JBRunCharge(s,c,v,&JBHooks[0].charge);}
static void JBCharge1(UIView *s,SEL c,double v) {JBRunCharge(s,c,v,&JBHooks[1].charge);}
static void JBWindow0(UIView *s,SEL c) {JBRunVoid(s,c,&JBHooks[0].window);}
static void JBWindow1(UIView *s,SEL c) {JBRunVoid(s,c,&JBHooks[1].window);}
static void JBRunTraits(UIView *s,SEL c,UITraitCollection *v,_Atomic(IMP) *slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL,id))original)(s,c,v);completed=YES;}
 @finally {JBEndNative(s,tracked,completed);}
}
static void JBTint0(UIView *s,SEL c) {JBRunVoid(s,c,&JBHooks[0].tint);}
static void JBTint1(UIView *s,SEL c) {JBRunVoid(s,c,&JBHooks[1].tint);}
static void JBTraits0(UIView *s,SEL c,UITraitCollection *v) {JBRunTraits(s,c,v,&JBHooks[0].traits);}
static void JBTraits1(UIView *s,SEL c,UITraitCollection *v) {JBRunTraits(s,c,v,&JBHooks[1].traits);}
static void JBSwap(Class cls,SEL sel,IMP replacement,_Atomic(IMP) *slot) {
 Method inherited=class_getInstanceMethod(cls,sel);
 IMP original=method_getImplementation(inherited);
 if(!original || original==replacement) return;
 atomic_store_explicit(slot,original,memory_order_release);
 if(class_addMethod(cls,sel,replacement,method_getTypeEncoding(inherited))) return;
 IMP previous=method_setImplementation(class_getInstanceMethod(cls,sel),replacement);
 if(previous && previous!=replacement) atomic_store_explicit(slot,previous,memory_order_release);
}

/* ============================================================================
 * 1.0.32 信号图标替换子系统（蜂窝信号格）
 * 复用电池那套成熟机制：状态栏层级 + 特征 getter 识别 host → 递归隐藏原生子层 →
 * 加一个 CALayer container，contents 放 JBSignalDraw 渲染的位图 → 偏好/Darwin 通知实时刷新。
 * 类名 iOS14–17 稳定：_UIStatusBarCellularSignalView（父类 _UIStatusBarSignalView），
 * 自带 numberOfActiveBars（激活格数）/ numberOfBars（总格数）。
 * ==========================================================================*/
static BOOL JBSigEnabled=NO;
static int JBSigShape=0;
static double JBSigScale=1.0;  /* 1.0.33 同版本：信号整体缩放 0.50-1.30 */
static int JBSigMode=-1;        /* 1.0.33 hub：-1 自动(按真机卡数)，0 强制单卡，1 强制双卡 */
static CGFloat JBSigMaxEffH=0.0; /* 已见 host 的最大有效高度，用于主/副卡相对判定 */
static NSHashTable<UIView *> *JBSigHosts;
static char JBSigStateKey;
static char JBSigCallKey;
static NSString *JBSigContainerKey;
static NSString *JBSigSnapshotsKey;
static NSString *JBSigSuppressedKey;
static NSString *JBSigScaleKey;
static char JBSigDualSigKey;    /* 双卡容器 combo 重绘签名（associated object key） */
static char JBSigDualDumpKey;  /* 双卡容器子树 dump 签名（associated object key） */

static void JBSigKeysInit(void) {
 if(JBSigContainerKey) return;
 JBSigContainerKey=JBStr("sigContainer");
 JBSigSnapshotsKey=JBStr("sigSnapshots");
 JBSigSuppressedKey=JBStr("sigSuppressed");
 JBSigScaleKey=JBStr("sigScale");
}

/* 启动时 dump 所有状态栏信号相关类，真机日志可确认实际类名 / 方法 / ivar */
static void JBSigLogClasses(void) {
 int count=objc_getClassList(NULL,0);
 if(count<=0) return;
 Class *classes=(Class *)malloc(sizeof(Class)*(size_t)count);
 if(!classes) return;
 count=objc_getClassList(classes,count);
 for(int i=0;i<count;i++) {
  Class cls=classes[i]; const char *name=class_getName(cls);
  if(!name || !strstr(name,"Signal")) continue;
  if(!(strstr(name,"StatusBar")||strstr(name,"Cellular"))) continue;
  Class super=class_getSuperclass(cls);
  BOOL view=super && [cls isSubclassOfClass:UIView.class];
  BOOL active=class_getInstanceMethod(cls,JBSel("numberOfActiveBars"))!=NULL;
  BOOL bars=class_getInstanceMethod(cls,JBSel("numberOfBars"))!=NULL;
  BOOL layout=class_getInstanceMethod(cls,@selector(layoutSubviews))!=NULL;
  BOOL setActive=class_getInstanceMethod(cls,JBSel("setNumberOfActiveBars:"))!=NULL;
  JBLog("sigclass %s view=%d active=%d bars=%d setActive=%d layout=%d super=%s",
        name,view,active,bars,setActive,layout,super?class_getName(super):"-");
 }
 free(classes);
}

/* 递归隐藏 host 上除我们 container 外的所有原生子层，快照 opacity 供恢复。
 * snap 是 weakToStrong 的 NSMapTable（key=layer 弱引用，value=NSNumber 强引用），
 * 与电池侧 JBReveal 用的快照同型，key 不要求 NSCopying。 */
static void JBSigHideTree(CALayer *layer,CALayer *container,NSMapTable *snap) {
 for(CALayer *sub in layer.sublayers) {
  if(sub==container) continue;
  [snap setObject:@(sub.opacity) forKey:sub];
  sub.opacity=0.0f;
  JBSigHideTree(sub,container,snap);
 }
}
static void JBSigReveal(NSMutableDictionary *state) {
 if(!state || ![state[JBSigSuppressedKey] boolValue]) return;
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 ((CALayer *)state[JBSigContainerKey]).hidden=YES;
 NSMapTable *snap=state[JBSigSnapshotsKey];
 for(CALayer *layer in snap.keyEnumerator) {
  NSNumber *opacity=[snap objectForKey:layer];
  if(layer && opacity) layer.opacity=opacity.floatValue;
 }
 state[JBSigSuppressedKey]=@NO;
 [CATransaction commit];
}
static void JBSigRestore(UIView *host) {
 JBSigKeysInit();
 NSMutableDictionary *state=objc_getAssociatedObject(host,&JBSigStateKey);
 if(!state) return;
 JBSigReveal(state);
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 [((CALayer *)state[JBSigContainerKey]) removeFromSuperlayer];
 [CATransaction commit];
 objc_setAssociatedObject(host,&JBSigStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/* 把真机卡数（当前存活的状态栏信号宿主数 >=2 视为双卡）上报给设置页，
 * 仅用于「单卡｜双卡」切换器的首次默认选中；状态栏主/副卡渲染仍以每次实时
 * hostCount/effH 判定为准。只在 0/1 翻转时写一次偏好，避免 layout 高频落盘。
 * 该上报在信号开关关闭时也会发生（hook 先收集宿主，之后才判断 enabled）。 */
static void JBSigReportDual(NSUInteger hostCount) {
 static int lastReported = -1;
 if(hostCount < 1) return;
 int dual = (hostCount >= 2) ? 1 : 0;
 if(dual == lastReported) return;
 lastReported = dual;
 JBDomainInit();
 if(!JBDomain) return;
 CFNumberRef number = CFNumberCreate(NULL, kCFNumberIntType, &dual);
 if(number) {
  CFStringRef key = CFStringCreateWithCString(NULL, "DeviceDualSIM", kCFStringEncodingUTF8);
  if(key) {
   CFPreferencesSetAppValue(key, number, JBDomain);
   CFPreferencesAppSynchronize(JBDomain);
   CFRelease(key);
  }
  CFRelease(number);
 }
 JBLog("sig report DeviceDualSIM=%d hosts=%lu", dual, (unsigned long)hostCount);
}
static BOOL JBSigBeginNative(UIView *host) {
 if(!NSThread.isMainThread) return NO;
 NSUInteger depth=[(NSNumber *)objc_getAssociatedObject(host,&JBSigCallKey) unsignedIntegerValue];
 [JBSigHosts addObject:host];
 JBSigReportDual(JBSigHosts.count);
 if(depth==0) JBSigReveal(objc_getAssociatedObject(host,&JBSigStateKey));
 objc_setAssociatedObject(host,&JBSigCallKey,@(depth+1),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 return YES;
}
static void JBSigApply(UIView *host);
static void JBSigApplyRetainedAdapter(void *context) {
 UIView *host=(__bridge_transfer UIView *)context;
 if(host) JBSigApply(host);
}
static void JBSigUpdate(UIView *host) {
 if(NSThread.isMainThread) JBSigApply(host);
 else dispatch_async_f(dispatch_get_main_queue(),(void *)CFBridgingRetain(host),JBSigApplyRetainedAdapter);
}
static void JBSigEndNative(UIView *host,BOOL tracked,BOOL completed) {
 NSUInteger depth=[(NSNumber *)objc_getAssociatedObject(host,&JBSigCallKey) unsignedIntegerValue];
 if(tracked && depth) {
  depth--;
  if(depth) {objc_setAssociatedObject(host,&JBSigCallKey,@(depth),OBJC_ASSOCIATION_RETAIN_NONATOMIC);return;}
  objc_setAssociatedObject(host,&JBSigCallKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 if(completed) JBSigUpdate(host);
 else if(NSThread.isMainThread) JBSigRestore(host);
}
/* ==========================================================================
 * 双卡容器级渲染（1.0.33 修复 iOS16.5 真机双卡「上下两排相同方块」）
 *
 * 真机日志：iOS16.5 双卡总容器 _UIStatusBarDualCellularSignalView 内，主/副卡
 * 各有 _UIStatusBarCellularSmallSignalView(21.7x9) 与其内部
 * _UIStatusBarCellularFlatSignalView(21.7x4)；hook 父类
 * _UIStatusBarCellularSignalView 使两类子类都触发，旧「高度<13.5 判副卡」在
 * 主副宿主同为 9pt 时全部误判 secondary，主卡递增条丢失，4 个 host 各画一排
 * 点重叠成上下两排相同方块。
 *
 * 新方案：宿主位于 DualCellularSignal 容器内且非强制单卡时，由容器统一画一张
 * 「上主卡递增条 + 下副卡等大点」combo（复用设置页同一套
 * JBSignalCreateDualImage，逐列对齐），隐藏容器内全部原生信号子层；内部
 * Small/Flat host 不再各自绘制。单卡机 / 强制单卡 / 找不到容器时回退旧路径。
 * ==========================================================================*/

/* 沿 superview 链找双卡总容器（类名含 DualCellularSignal）。 */
static UIView *JBSigFindDualContainer(UIView *host) {
 UIView *p=host.superview;
 for(unsigned i=0;p && i<10;i++,p=p.superview) {
  const char *cn=class_getName(p.class);
  if(cn && strstr(cn,"DualCellularSignal")) return p;
 }
 return nil;
}

/* 安全读取信号视图 active/total（已夹取到 0..4）。 */
static BOOL JBSigReadBars(UIView *v,long long *active,long long *total) {
 if(!v || ![v respondsToSelector:JBSel("numberOfActiveBars")] ||
    ![v respondsToSelector:JBSel("numberOfBars")]) return NO;
 long long a=((long long(*)(id,SEL))objc_msgSend)(v,JBSel("numberOfActiveBars"));
 long long t=((long long(*)(id,SEL))objc_msgSend)(v,JBSel("numberOfBars"));
 if(t<=0) t=4;
 if(t>8) t=4;
 if(a<0) a=0;
 if(a>t) a=t;
 if(active) *active=a;
 if(total) *total=t;
 return YES;
}

/* 兼容旧 SDK：CGRectIsValid 在 iOS16.5 SDK 未声明，自行判定非 null 且有限正尺寸。 */
static inline BOOL JBSigRectValid(CGRect r) {
 return !CGRectIsNull(r)
  && isfinite((double)r.origin.x) && isfinite((double)r.origin.y)
  && isfinite((double)r.size.width) && isfinite((double)r.size.height)
  && r.size.width>0.0 && r.size.height>0.0;
}

/* 递归收集容器内所有信号视图换算到 dual 坐标系后的 frame 并集，
 * 并取最靠上（y 最小＝主卡/蜂窝数据卡）与最靠下（y 最大＝副卡）两组的 active。
 * bottomActive/bottomTotal 可传 NULL（旧矢量 combo 只用主卡）。 */
static CGRect JBSigDualBars(UIView *dual,long long *topActive,long long *topTotal,
                            long long *bottomActive,long long *bottomTotal) {
 CGRect unionRect=CGRectNull;
 double bestY=1e9,worstY=-1e9;
 long long bestA=4,bestT=4,worstA=0,worstT=4;
 NSMutableArray *stack=[NSMutableArray arrayWithObject:dual];
 while(stack.count) {
  UIView *v=stack.lastObject;
  [stack removeLastObject];
  if(v!=dual) {
   long long a=0,t=0;
   if(JBSigReadBars(v,&a,&t)) {
    CGRect rf=[dual convertRect:v.bounds fromView:v];
    if(JBSigRectValid(rf) && rf.size.width>0.5 && rf.size.height>0.5) {
     unionRect=CGRectIsNull(unionRect)?rf:CGRectUnion(unionRect,rf);
     if(rf.origin.y<bestY) {bestY=rf.origin.y;bestA=a;bestT=t;}
     if(rf.origin.y>worstY) {worstY=rf.origin.y;worstA=a;worstT=t;}
    }
   }
  }
  for(UIView *sub in v.subviews) [stack addObject:sub];
 }
 if(topActive) *topActive=bestA;
 if(topTotal) *topTotal=bestT;
 if(bottomActive) *bottomActive=worstA;
 if(bottomTotal) *bottomTotal=worstT;
 return unionRect;
}

/* 递归 dump 双卡容器子树（仅在签名变化时由 JBSigDumpDualTree 调用）。 */
static void JBSigDumpNode(UIView *v,UIView *dual,int depth) {
 if(!v || depth>6) return;
 CGRect rf=[dual convertRect:v.bounds fromView:v];
 long long a=0,t=0;
 BOOL has=JBSigReadBars(v,&a,&t);
 JBLog("dual tree d%d %s frame=(%.1f,%.1f %.1fx%.1f) hidden=%d alpha=%.2f bars=%s%lld/%lld",
       depth,class_getName(v.class),rf.origin.x,rf.origin.y,rf.size.width,rf.size.height,
       v.hidden?1:0,v.alpha,has?"":"-",has?a:0,has?t:0);
 for(UIView *sub in v.subviews) JBSigDumpNode(sub,dual,depth+1);
}

/* 子树签名变化时 dump 一次，避免 layout 高频刷日志。
 * 用 C 缓冲拼签名（SB 侧禁 NSString 字面量），再 JBStr 转 NSString 比较。 */
static void JBSigDumpDualTree(UIView *dual) {
 char sigBuf[4096];
 size_t off=0;
 NSMutableArray *stack=[NSMutableArray arrayWithObject:dual];
 while(stack.count) {
  UIView *v=stack.lastObject;
  [stack removeLastObject];
  CGRect rf=[dual convertRect:v.bounds fromView:v];
  long long a=0,t=0; BOOL has=JBSigReadBars(v,&a,&t);
  size_t remain=sizeof(sigBuf)-off;
  int n=snprintf(sigBuf+off,remain,
      "%s|%.1f,%.1f,%.1f,%.1f|%d|%lld/%lld|",
      class_getName(v.class),rf.origin.x,rf.origin.y,rf.size.width,rf.size.height,
      v.hidden?1:0,has?a:-1,has?t:-1);
  if(n<0) break;
  size_t written=(size_t)n;
  if(written>=remain) written=remain-1; /* 截断保护，off 不越界 */
  off+=written;
  if(off>=sizeof(sigBuf)-1) break;
  for(UIView *sub in v.subviews) [stack addObject:sub];
 }
 NSString *sig=JBStr(sigBuf);
 NSString *last=objc_getAssociatedObject(dual,&JBSigDualDumpKey);
 if(last && [last isEqualToString:sig]) return;
 objc_setAssociatedObject(dual,&JBSigDualDumpKey,sig,OBJC_ASSOCIATION_COPY_NONATOMIC);
 JBLog("dual tree begin cls=%s dualB=%.1fx%.1f dualFrame=(%.1f,%.1f)",
       class_getName(dual.class),dual.bounds.size.width,dual.bounds.size.height,
       dual.frame.origin.x,dual.frame.origin.y);
 JBSigDumpNode(dual,dual,0);
}

/* 容器级 combo 绘制。active/total 来自触发本次 layout 的内部 host（仅作兜底，
 * 实际主卡格数由 JBSigDualUnion 取最靠上的信号视图）。 */
static void JBSigApplyDualContainer(UIView *dual,long long active,long long total) {
 if(!dual || !dual.window) return;
 JBSigKeysInit();
 CGFloat W=dual.bounds.size.width,H=dual.bounds.size.height;
 if(W<2.0 || H<2.0) return;

 long long topA=active,topT=total,botA=0,botT=4;
 CGRect unionRect=JBSigDualBars(dual,&topA,&topT,&botA,&botT);
 /* 几何无效（子视图尚未布局 / 被系统隐藏 / App 切换过渡态）时绝不隐藏原生，
  * 避免「原生已藏、combo 没画」的空白；等下一次有效 layout 再处理。 */
 if(!JBSigRectValid(unionRect) || unionRect.size.width<2.0 || unionRect.size.height<2.0) {
  JBLog("dual combo skip cls=%s reason=union-invalid dualB=%.1fx%.1f",class_getName(dual.class),W,H);
  return;
 }
 CGRect fitRect=unionRect;

 int style=JBSigShape;
 BOOL weird=JBWeirdIsStyle(style);
 double sc=JBPixelScale();

 /* 先预算几何，异常小则放弃，不进入 hide。 */
 double frameW,frameH;
 if(weird) {
  /* 奇葩整图 36:22 横向：以 union 宽为基准外扩、高度按比例；高度/宽度双上限，
   * 防止压到相邻 WiFi/电池；位图内部还会 aspect-fit，绝不拉伸。 */
  double ar=JB_WEIRD_W_PT/JB_WEIRD_H_PT;
  double availW=fitRect.size.width*1.18;
  double availH=fmax(fitRect.size.height*1.12,dual.bounds.size.height*1.25);
  frameW=availW; frameH=frameW/ar;
  if(frameH>availH){ frameH=availH; frameW=frameH*ar; }
  double capW=fitRect.size.width*1.40;
  if(frameW>capW){ frameW=capW; frameH=frameW/ar; }
  frameW=JBSnap(frameW,sc); frameH=JBSnap(frameH,sc);
 } else {
  frameW=JBSnap(fitRect.size.width*1.08,sc);
  frameH=JBSnap(frameW*(112.0/120.0),sc);
  double capH=fmax(fitRect.size.height*2.4,dual.bounds.size.height*2.6);
  if(frameH>capH) frameH=JBSnap(capH,sc);
  double capW=fitRect.size.width*1.30;
  if(frameW>capW) frameW=JBSnap(capW,sc);
  frameW=JBSnap(frameW,sc); frameH=JBSnap(frameH,sc);
 }
 if(!(frameW>=4.0) || !(frameH>=4.0)) {
  JBLog("dual combo skip cls=%s reason=frame-tiny weird=%d frame=%.1fx%.1f fit=%.1fx%.1f",
        class_getName(dual.class),weird?1:0,frameW,frameH,fitRect.size.width,fitRect.size.height);
  return;
 }

 /* 重绘签名：几何/格数/样式/缩放/模式变化才重建位图，避免 layout 高频重绘。 */
 char sigBuf[224];
 snprintf(sigBuf,sizeof(sigBuf),"%.2f,%.2f,%.2f,%.2f,%lld,%lld,%lld,%d,%.2f,%d,%d,%.2f,%.2f",
          fitRect.origin.x,fitRect.origin.y,fitRect.size.width,fitRect.size.height,
          topA,topT,botA,style,sc,JBSigMode,weird?1:0,JBSigOffX,JBSigOffY);
 NSString *sig=JBStr(sigBuf);
 NSString *lastSig=objc_getAssociatedObject(dual,&JBSigDualSigKey);
 BOOL same=(lastSig && [lastSig isEqualToString:sig]);

 NSMutableDictionary *state=objc_getAssociatedObject(dual,&JBSigStateKey);
 BOOL created=NO;
 if(!state) {
  created=YES;
  state=[NSMutableDictionary dictionary];
  state[JBSigSnapshotsKey]=[NSMapTable weakToStrongObjectsMapTable];
  CALayer *container=[CALayer layer];
  container.name=JBStr("JiboDualSignalIcon");
  container.zPosition=10;
  CALayer *scaleLayer=[CALayer layer];
  scaleLayer.name=JBStr("JiboDualSignalScale");
  [container addSublayer:scaleLayer];
  [dual.layer addSublayer:container];
  state[JBSigContainerKey]=container;
  state[JBSigScaleKey]=scaleLayer;
  objc_setAssociatedObject(dual,&JBSigStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 CALayer *container=state[JBSigContainerKey];
 CALayer *scaleLayer=state[JBSigScaleKey];

 /* 挂载自愈：App 切换 / 系统重建子 layer 后 container 可能被移出 dual.layer，
  * 但 associated state 仍缓存它；检测到脱离就重新挂回，否则会「原生被藏、combo 孤儿」空白。 */
 BOOL reattached=NO;
 if(container && container.superlayer!=dual.layer) {
  [dual.layer addSublayer:container];
  reattached=YES;
 }
 if(scaleLayer && scaleLayer.superlayer!=container) {
  [container addSublayer:scaleLayer];
  reattached=YES;
 }
 if(container) { container.hidden=NO; container.opacity=1.0f; }
 if(scaleLayer) scaleLayer.hidden=NO;

 /* 每次都先恢复再重新隐藏，保证系统重建的原生子层也被盖住（幂等）。 */
 JBSigReveal(state);
 NSMapTable *snap=state[JBSigSnapshotsKey];
 [snap removeAllObjects];
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 JBSigHideTree(dual.layer,container,snap);
 state[JBSigSuppressedKey]=@YES;
 container.hidden=NO;

 if(!same || reattached) {
  /* 宽度优先：combo 设计盒 120x112（宽高比 1.071），按信号区宽度定画布、
   * 高度按同比例，内部 fmin fit 时恰好填满；垂直居中于实际子视图并集。
   * 宽松上限防止异常几何压到相邻 WiFi/电池。reattached 时即使签名相同也重设。 */
  container.anchorPoint=CGPointMake(0.5,0.5);
  container.bounds=CGRectMake(0,0,frameW,frameH);
  container.position=CGPointMake(CGRectGetMidX(fitRect)+JBSigOffX,CGRectGetMidY(fitRect)+JBSigOffY);
  if(scaleLayer) {
   scaleLayer.bounds=CGRectMake(0,0,frameW,frameH);
   scaleLayer.position=CGPointMake(frameW*0.5,frameH*0.5);
   CGFloat ss=(CGFloat)JBSigScale;
   if(!(ss>0.0)||!isfinite((double)ss)) ss=1.0;
   if(ss<0.5) ss=0.5;
   if(ss>1.3) ss=1.3;
   scaleLayer.transform=CATransform3DMakeScale(ss,ss,1.0);
  }
  CGImageRef img=weird
    ? JBWeirdSignalCreateImage(style,(int)topA,(int)botA,frameW,frameH,sc)
    : JBSignalCreateDualImage(style,(int)topA,(int)topT,frameW,frameH,sc);
  if(img && scaleLayer) {
   scaleLayer.contents=(__bridge id)img;
   scaleLayer.contentsScale=sc;
   CGImageRelease(img);
   objc_setAssociatedObject(dual,&JBSigDualSigKey,sig,OBJC_ASSOCIATION_COPY_NONATOMIC);
   JBLog("dual combo cls=%s dualB=%.1fx%.1f fit=(%.1f,%.1f %.1fx%.1f) frame=%.1fx%.1f active=%lld/%lld sim2=%lld style=%d weird=%d scale=%.2f reattach=%d created=%d -> draw",
         class_getName(dual.class),W,H,
         fitRect.origin.x,fitRect.origin.y,fitRect.size.width,fitRect.size.height,
         frameW,frameH,topA,topT,botA,style,weird?1:0,JBSigScale,reattached,created);
  } else {
   JBSigReveal(state); /* 出图失败：恢复原生，避免空白；不记录签名以便下次重试 */
  }
 }
 /* 子树 dump 内部按结构签名去重；首次 / 子树重建 / 出图失败都能拿到真实几何。 */
 JBSigDumpDualTree(dual);
 [CATransaction commit];
}

static void JBSigApply(UIView *host) {
 if(![NSThread isMainThread]) return;
 /* 双保险：信号只 hook 蜂窝专用类，正常不会进 WiFi；若某机型缺蜂窝类导致基类
  * _UIStatusBarSignalView 被 hook，WiFi 实例会进入这里，必须立即恢复并跳过，
  * 交给 WiFi 子系统 JBWifApply 处理，避免两子系统在同一视图叠加。 */
 const char *sigCn=object_getClassName(host);
 if(sigCn && strstr(sigCn,"Wifi")) { JBSigKeysInit(); JBSigRestore(host); return; }
 JBSigKeysInit();
 [JBSigHosts addObject:host];
 JBDuoCollectSignal(host);
 if([(NSNumber *)objc_getAssociatedObject(host,&JBSigCallKey) unsignedIntegerValue]) return;
 NSString *logName=NSStringFromClass(host.class);
 Class sigSup=class_getSuperclass(host.class);
 NSString *sigSupName=sigSup?NSStringFromClass(sigSup):JBStr("-");
 UIView *sigSV=host.superview;
 NSString *sigSVName=sigSV?NSStringFromClass(sigSV.class):JBStr("-");
 CGAffineTransform sigTF=host.layer.affineTransform;
 UIView *sigDualBox=JBSigFindDualContainer(host);
 if(JBShouldLog([JBStr("sigenter/") stringByAppendingString:logName],12))
  JBLog("sig apply %s super=%s enabled=%d window=%d statusbar=%d sv=%s bounds=%.1fx%.1f@(%.1f,%.1f) tf=%.3f,%.3f",
        object_getClassName(host),sigSupName.UTF8String,JBSigEnabled,host.window!=nil,JBIsStatusBar(host),
        sigSVName.UTF8String,CGRectGetWidth(host.bounds),CGRectGetHeight(host.bounds),
        host.bounds.origin.x,host.bounds.origin.y,sigTF.a,sigTF.d);
 if(!JBSigEnabled) {
  /* 全局开关关闭：任意 host 触发都清理容器 combo 并恢复原生。 */
  if(JBShouldLog([JBStr("sigskip/") stringByAppendingString:logName],12))
   JBLog("sig skip %s reason=disabled",object_getClassName(host));
  JBSigRestore(host);
  if(sigDualBox) JBSigRestore(sigDualBox);
  return;
 }
 if(!host.window || !JBIsStatusBar(host)) {
  /* 单个 host 临时不在窗 / 非状态栏（App 切换瞬间常见）：只恢复该 host，
   * 不 restore 共享 dual 容器，避免 4 个 host 互相撤掉已画好的 combo。 */
  if(JBShouldLog([JBStr("sigskip/") stringByAppendingString:logName],12))
   JBLog("sig skip %s reason=window/statusbar window=%d statusbar=%d dual=%p",
         object_getClassName(host),host.window!=nil,JBIsStatusBar(host),sigDualBox);
  JBSigRestore(host);
  return;
 }
 if(![host respondsToSelector:JBSel("numberOfActiveBars")] ||
    ![host respondsToSelector:JBSel("numberOfBars")]) {
  JBLog("sig skip %s reason=no-bars-selector dual=%p",object_getClassName(host),sigDualBox);
  JBSigRestore(host);
  return;
 }
 long long active=((long long(*)(id,SEL))objc_msgSend)(host,JBSel("numberOfActiveBars"));
 long long total=((long long(*)(id,SEL))objc_msgSend)(host,JBSel("numberOfBars"));
 if(total<=0) total=4;
 if(total>8) total=4;
 if(active<0) active=0;
 if(active>total) active=total;
 double hostW=CGRectGetWidth(host.bounds),hostH=CGRectGetHeight(host.bounds);
 if(hostW<2.0 || hostH<2.0) {
  if(JBShouldLog([JBStr("sigtiny/") stringByAppendingString:logName],12))
   JBLog("sig skip %s reason=tiny-bounds %.1fx%.1f dual=%p",object_getClassName(host),hostW,hostH,sigDualBox);
  JBSigRestore(host);
  return;
 }
 /* 有效高度：兼容 host.layer 被 affineTransform 缩放的情况（d 为 y 向缩放）。
  * 双卡状态栏主卡信号视图更高（约 16-22pt），副卡更矮（约 9-13pt）。
  * 主/副判定：host 数>=2 视为双卡；绝对阈值 13.5pt 兜底，再用已见最大高度的 0.72 相对判定。
  * 精确阈值待真机 sig apply 日志回传后按机型校准。 */
 double effH=hostH*fabs(sigTF.d);
 if(effH>JBSigMaxEffH) JBSigMaxEffH=effH;
 NSUInteger hostCount=JBSigHosts?JBSigHosts.count:1;
 /* SignalMode 手动选择直接决定状态栏渲染：-1 自动(按真机卡数/高度)，0 强制单卡，1 强制双卡。
  * autoDual 始终反映真机宿主数，用于强制单卡时仍能识别并恢复副卡矮宿主。 */
 int sigMode=JBSigMode;
 BOOL autoDual=(hostCount>=2);
 BOOL dual=autoDual;
 if(sigMode==0) dual=NO;
 else if(sigMode==1) dual=YES;
 /* 真机双卡容器：非强制单卡时由容器统一画 combo（上主卡条/下副卡点），
  * 内部 Small/Flat host 不再各自绘制，避免全 secondary + 父子重复；
  * 强制单卡先清掉容器 combo，交回下面的逐 host/原生逻辑。 */
 if(sigDualBox) {
  if(sigMode==0) JBSigRestore(sigDualBox);
  else { JBSigApplyDualContainer(sigDualBox,active,total); return; }
 }
 BOOL secondary=NO;
 if(autoDual) {
  /* 类名确定性主/副判定（iOS15–17 旧树与 iOS17 ST 树一致）：
   * 主信号基类名含连续 "CellularSignalView"；Small/Flat 子类名在 Cellular 与
   * SignalView 之间插入 Small/Flat，不含该连续子串。能走到这里的 host 其
   * sigDualBox 必为 nil（非空已在上方 DualContainer 分支走 combo 并 return），
   * 即不在双卡容器内。
   * 真机 15 Pro / iOS17.3.1 反馈「信号显示一条线 / 一排小方块」：ST 主状态栏
   * ForegroundView 下唯一可见的蜂窝信号就是该基类实例，bounds 仅 19.3x12.3
   * （effH≈12.3），低于旧 13.5 绝对阈值；叠加 JBSigHosts 累积多场景/隐藏 host
   * 致 hostCount>=2 误判 autoDual，主卡被误判 secondary 而改画
   * JBSignalCreateDotsImage 的 4 个小方块点（副卡样式）。基类主信号在此强制
   * primary 画递增柱；高度阈值仅对 Small/Flat 子类与通用基类兜底，保持旧树回退。 */
  const char *sigRoleCls=object_getClassName(host);
  BOOL sigIsMainBase=(sigRoleCls!=NULL
                      && strstr(sigRoleCls,"CellularSignalView")!=NULL
                      && strstr(sigRoleCls,"Small")==NULL
                      && strstr(sigRoleCls,"Flat")==NULL);
  if(sigIsMainBase) {
   secondary=NO;
  } else if(effH<13.5) {
   secondary=YES;
  } else if(JBSigMaxEffH>0.0 && effH<JBSigMaxEffH*0.72) {
   secondary=YES;
  }
 }
 /* 强制单卡：副卡宿主（矮 host）不画自定义层，恢复系统原生，避免出现两组皮肤 */
 if(sigMode==0 && secondary) {
  JBLog("sig force-single: restore secondary host effH=%.1f hosts=%lu",effH,(unsigned long)hostCount);
  JBSigRestore(host);
  return;
 }
 /* 强制双卡但本机只有一个信号宿主（单卡机）：在唯一 host 内画「上条下点」组合图模拟双卡 */
 BOOL combo=(sigMode==1 && hostCount<2);
 int sigStyle=JBSigShape;
 BOOL weird=JBWeirdIsStyle(sigStyle);
 /* 奇葩整图已含上/下两排：副卡矮 host 不再单独画点，直接恢复原生，避免两组皮肤 */
 if(weird && secondary) {
  JBLog("sig weird: restore secondary host effH=%.1f hosts=%lu",effH,(unsigned long)hostCount);
  JBSigRestore(host);
  return;
 }
 if(JBShouldLog([JBStr("sigok/") stringByAppendingString:logName],12))
  JBLog("sig apply %s super=%s active=%lld total=%lld bounds=%.1fx%.1f@(%.1f,%.1f) effH=%.1f tf=%.3f,%.3f hosts=%lu mode=%d autoDual=%d dual=%d role=%s combo=%d style=%d scale=%.2f -> draw",
        object_getClassName(host),sigSupName.UTF8String,active,total,hostW,hostH,
        host.bounds.origin.x,host.bounds.origin.y,effH,sigTF.a,sigTF.d,
        (unsigned long)hostCount,sigMode,(int)autoDual,(int)dual,
        secondary?"secondary":"primary",(int)combo,sigStyle,JBSigScale);

 NSMutableDictionary *state=objc_getAssociatedObject(host,&JBSigStateKey);
 if(!state) {
  state=[NSMutableDictionary dictionary];
  state[JBSigSnapshotsKey]=[NSMapTable weakToStrongObjectsMapTable];
  CALayer *container=[CALayer layer];
  container.name=JBStr("JiboSignalIcon");
  container.zPosition=10;
  /* 独立缩放层：container 负责在 host 上居中定位，scaleLayer 负责 SignalScale 缩放，
   * 二者 transform 互不干扰（与电池 scaleLayer 同一思路）。 */
  CALayer *scaleLayer=[CALayer layer];
  scaleLayer.name=JBStr("JiboSignalScale");
  [container addSublayer:scaleLayer];
  [host.layer addSublayer:container];
  state[JBSigContainerKey]=container;
  state[JBSigScaleKey]=scaleLayer;
  objc_setAssociatedObject(host,&JBSigStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 JBSigReveal(state);
 CALayer *container=state[JBSigContainerKey];
 CALayer *scaleLayer=state[JBSigScaleKey];
 /* 挂载自愈：App 切换 / 系统重建子 layer 后重新挂回 host.layer。 */
 if(container && container.superlayer!=host.layer) [host.layer addSublayer:container];
 if(scaleLayer && scaleLayer.superlayer!=container) [container addSublayer:scaleLayer];
 NSMapTable *snap=state[JBSigSnapshotsKey];
 [snap removeAllObjects];
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 JBSigHideTree(host.layer,container,snap);
 state[JBSigSuppressedKey]=@YES;
 container.hidden=NO;
 double sc=JBPixelScale();
 /* 轻微外扩给霓虹发光 / 电摩闪电留边；对称外扩不改变信号中心，也不会压到相邻 WiFi。
  * 用 bounds+position 显式居中到 host.bounds 中心，避免双卡副卡 host 的 bounds.origin
  * 非零或 anchorPoint 异常时 frame 定位偏移（双卡上下两行错位的常见来源）。
  * 副卡是小尺寸点状视图，外扩更小，让 4 个点尽量填满副卡 host。 */
 double padX=secondary?hostW*0.06:hostW*0.08;
 double padY=secondary?hostH*0.05:hostH*0.16;
 double frameW=JBSnap(hostW+padX*2.0,sc);
 double frameH=JBSnap(hostH+padY*2.0,sc);
 if(weird) {
  /* 奇葩整图 36:22 横向：单卡/无容器兜底时以状态栏高度为基准外扩，
   * 宽度按比例反推并设上限，避免压到相邻图标；位图内部 aspect-fit 不变形。 */
  double ar=JB_WEIRD_W_PT/JB_WEIRD_H_PT;
  double maxH=hostH*2.4;
  double fw=maxH*ar;
  double maxW=hostW*2.3;
  if(fw>maxW){ fw=maxW; maxH=fw/ar; }
  frameW=JBSnap(fw,sc);
  frameH=JBSnap(maxH,sc);
 } else if(combo) {
  /* 单卡机强制双卡：组合图设计盒 120x112，按宽度适配、高度按比例外扩，
   * 最多到 hostH*2.6，避免过度溢出状态栏；真机若错位再按日志微调。 */
  double comboH=frameW*(112.0/120.0);
  double maxH=hostH*2.6;
  if(comboH>maxH) comboH=maxH;
  frameH=JBSnap(comboH,sc);
 }
 container.anchorPoint=CGPointMake(0.5,0.5);
 container.bounds=CGRectMake(0,0,frameW,frameH);
 container.position=CGPointMake(CGRectGetMidX(host.bounds)+JBSigOffX,CGRectGetMidY(host.bounds)+JBSigOffY);
 if(scaleLayer) {
  scaleLayer.bounds=CGRectMake(0,0,frameW,frameH);
  scaleLayer.position=CGPointMake(frameW*0.5,frameH*0.5);
  CGFloat ss=(CGFloat)JBSigScale;
  if(!(ss>0.0)||!isfinite((double)ss)) ss=1.0;
  if(ss<0.5) ss=0.5;
  if(ss>1.3) ss=1.3;
  scaleLayer.transform=CATransform3DMakeScale(ss,ss,1.0);
 }
 /* 奇葩位图整图（单卡兜底 sim2=0 暗槽）；否则单卡强制双卡画组合图，
  * 真机双卡主卡画递增条、副卡画主题色点。 */
 const char *sigKind=weird?"weird":(combo?"dual":(secondary?"dots":"bars"));
 CGImageRef img=weird
   ? JBWeirdSignalCreateImage(sigStyle,(int)active,0,frameW,frameH,sc)
   : (combo
      ? JBSignalCreateDualImage(sigStyle,(int)active,(int)total,frameW,frameH,sc)
      : (secondary
         ? JBSignalCreateDotsImage(sigStyle,(int)active,(int)total,frameW,frameH,sc)
         : JBSignalCreateImage(sigStyle,(int)active,(int)total,frameW,frameH,sc)));
 if(img && scaleLayer) {
  scaleLayer.contents=(__bridge id)img;
  scaleLayer.contentsScale=sc;
  CGImageRelease(img);
  /* 1.0.41 同号修复：打印实际走的绘制分支与几何，便于真机确认主卡已走 bars 而非 dots。 */
  if(JBShouldLog([JBStr("sigdraw/") stringByAppendingString:logName],12))
   JBLog("sig draw %s kind=%s role=%s frame=%.1fx%.1f active=%lld/%lld style=%d -> ok",
         object_getClassName(host),sigKind,secondary?"secondary":"primary",
         frameW,frameH,active,total,sigStyle);
 } else if(img) {
  CGImageRelease(img);
 }
 [CATransaction commit];
}

typedef struct {Class cls; _Atomic(IMP) layout,window,active,traits;} JBSigHook;
static JBSigHook JBSigHooks[2];

static void JBSigRunVoid(UIView *s,SEL c,_Atomic(IMP)*slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBSigBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL))original)(s,c);completed=YES;}
 @finally {JBSigEndNative(s,tracked,completed);}
}
static void JBSigRunBars(UIView *s,SEL c,long long v,_Atomic(IMP)*slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBSigBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL,long long))original)(s,c,v);completed=YES;}
 @finally {JBSigEndNative(s,tracked,completed);}
}
static void JBSigRunTraits(UIView *s,SEL c,UITraitCollection *v,_Atomic(IMP)*slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBSigBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL,id))original)(s,c,v);completed=YES;}
 @finally {JBSigEndNative(s,tracked,completed);}
}
static void JBSigLayout0(UIView *s,SEL c){JBSigRunVoid(s,c,&JBSigHooks[0].layout);}
static void JBSigLayout1(UIView *s,SEL c){JBSigRunVoid(s,c,&JBSigHooks[1].layout);}
static void JBSigWindow0(UIView *s,SEL c){JBSigRunVoid(s,c,&JBSigHooks[0].window);}
static void JBSigWindow1(UIView *s,SEL c){JBSigRunVoid(s,c,&JBSigHooks[1].window);}
static void JBSigActive0(UIView *s,SEL c,long long v){JBSigRunBars(s,c,v,&JBSigHooks[0].active);}
static void JBSigActive1(UIView *s,SEL c,long long v){JBSigRunBars(s,c,v,&JBSigHooks[1].active);}
static void JBSigTraits0(UIView *s,SEL c,UITraitCollection *v){JBSigRunTraits(s,c,v,&JBSigHooks[0].traits);}
static void JBSigTraits1(UIView *s,SEL c,UITraitCollection *v){JBSigRunTraits(s,c,v,&JBSigHooks[1].traits);}

/* ============================================================================
 * 1.0.37 iOS17+ 新状态栏（STUIStatusBar）信号类兼容
 *
 * 真机 15 Pro Max / iOS17.1 日志：旧 _UIStatusBarCellularSignalView 虽 hook 成功，
 * 但状态栏实际使用 iOS17 重构后的 STUIStatusBarCellularSignalView 平行类树
 * （STUIStatusBarCellularSignalView : STUIStatusBarSignalView :
 *  STUIStatusBarPersistentAnimationView），不继承旧 _UIStatusBar 系列，旧 hook
 * 回调不触发 -> JBSigHosts 恒为 0 -> 日志反复 reload signal hosts=0、开关无效。
 *
 * 只 hook 蜂窝专用的 3 个类（Cellular / Small / Flat）；刻意不 hook 通用基类
 * STUIStatusBarSignalView，因为 STUIStatusBarWifiSignalView 也继承它，hook 基类
 * 会误伤 WiFi。Small/Flat 与 Cellular 有继承关系：每个槽用独立 trampoline（固定
 * 取本槽 original，不按 self 反查），JBSwap 对「类自身未实现」的方法走
 * class_addMethod 新增、不改父类 Method，调用链沿 子类回调->父类回调->原生 单向
 * 向下不成环；配合 JBSigBegin/EndNative 的 depth 计数，多层嵌套也只在最外层 apply 一次。
 * 渲染 / host 收集 / 双卡容器全部复用旧子系统，本块只负责把 ST 类的回调接进来。
 * ==========================================================================*/
typedef struct {Class cls; _Atomic(IMP) layout,window,active,traits;} JBSigSTHook;
#define JBSIG_ST_MAX 4
static JBSigSTHook JBSigSTHooks[JBSIG_ST_MAX];

/* 每个槽一套独立 trampoline：固定取本槽 original。若改用统一回调按 self 反查槽，
 * 在继承链上（子类未实现某方法、slot.original 指向父类 trampoline）会形成
 * 子类->父类->子类 的递归；独立函数彻底规避。 */
#define JBSIG_ST_DEFINE(i) \
static void JBSigSTLayout##i(UIView *s,SEL c){JBSigRunVoid(s,c,&JBSigSTHooks[i].layout);} \
static void JBSigSTWindow##i(UIView *s,SEL c){JBSigRunVoid(s,c,&JBSigSTHooks[i].window);} \
static void JBSigSTActive##i(UIView *s,SEL c,long long v){JBSigRunBars(s,c,v,&JBSigSTHooks[i].active);} \
static void JBSigSTTraits##i(UIView *s,SEL c,UITraitCollection *v){JBSigRunTraits(s,c,v,&JBSigSTHooks[i].traits);}
JBSIG_ST_DEFINE(0)
JBSIG_ST_DEFINE(1)
JBSIG_ST_DEFINE(2)
JBSIG_ST_DEFINE(3)
static IMP const JBSigSTLayoutImp[JBSIG_ST_MAX]={(IMP)JBSigSTLayout0,(IMP)JBSigSTLayout1,(IMP)JBSigSTLayout2,(IMP)JBSigSTLayout3};
static IMP const JBSigSTWindowImp[JBSIG_ST_MAX]={(IMP)JBSigSTWindow0,(IMP)JBSigSTWindow1,(IMP)JBSigSTWindow2,(IMP)JBSigSTWindow3};
static IMP const JBSigSTActiveImp[JBSIG_ST_MAX]={(IMP)JBSigSTActive0,(IMP)JBSigSTActive1,(IMP)JBSigSTActive2,(IMP)JBSigSTActive3};
static IMP const JBSigSTTraitsImp[JBSIG_ST_MAX]={(IMP)JBSigSTTraits0,(IMP)JBSigSTTraits1,(IMP)JBSigSTTraits2,(IMP)JBSigSTTraits3};

static void JBSigInstallST(void) {
 static const char *names[]={
  "STUIStatusBarCellularSignalView",
  "STUIStatusBarCellularSmallSignalView",
  "STUIStatusBarCellularFlatSignalView"
 };
 for(unsigned i=0;i<sizeof(names)/sizeof(names[0]);i++) {
  if(JBSigSTHooks[i].cls) continue;
  Class cls=objc_getClass(names[i]);
  if(!cls || ![cls isSubclassOfClass:UIView.class]) {
   JBLog("sig install: candidate %s missing",names[i]);
   continue;
  }
  Method mActive=class_getInstanceMethod(cls,JBSel("numberOfActiveBars"));
  Method mBars=class_getInstanceMethod(cls,JBSel("numberOfBars"));
  if(!JBSignature(cls,@selector(layoutSubviews),"v",NULL) ||
     !JBSignature(cls,@selector(didMoveToWindow),"v",NULL) ||
     !mActive || !mBars) {
   JBLog("sig install: %s rejected layout=%d window=%d active=%d bars=%d",names[i],
    JBSignature(cls,@selector(layoutSubviews),"v",NULL),
    JBSignature(cls,@selector(didMoveToWindow),"v",NULL),
    mActive!=NULL,mBars!=NULL);
   continue;
  }
  JBSigSTHooks[i].cls=cls;
  JBLog("sig install: hooked %s activeType=%s barsType=%s",names[i],
   mActive?method_getTypeEncoding(mActive):"-",
   mBars?method_getTypeEncoding(mBars):"-");
  JBSwap(cls,@selector(layoutSubviews),JBSigSTLayoutImp[i],&JBSigSTHooks[i].layout);
  JBSwap(cls,@selector(didMoveToWindow),JBSigSTWindowImp[i],&JBSigSTHooks[i].window);
  Method mSet=class_getInstanceMethod(cls,JBSel("setNumberOfActiveBars:"));
  if(mSet) JBSwap(cls,JBSel("setNumberOfActiveBars:"),JBSigSTActiveImp[i],&JBSigSTHooks[i].active);
  if(JBSignature(cls,@selector(traitCollectionDidChange:),"v","@"))
   JBSwap(cls,@selector(traitCollectionDidChange:),JBSigSTTraitsImp[i],&JBSigSTHooks[i].traits);
 }
}

static void JBSigInstall(void) {
 const char *names[]={"_UIStatusBarCellularSignalView","_UIStatusBarSignalView"};
 for(unsigned i=0;i<2;i++) {
  if(JBSigHooks[i].cls) continue;
  Class cls=objc_getClass(names[i]);
  if(!cls || ![cls isSubclassOfClass:UIView.class]) {JBLog("sig install: candidate %s missing",names[i]);continue;}
  BOOL related=NO;
  for(unsigned j=0;j<2;j++) if(JBSigHooks[j].cls &&
      ([cls isSubclassOfClass:JBSigHooks[j].cls] || [JBSigHooks[j].cls isSubclassOfClass:cls])) related=YES;
  if(related) continue;
  if(!JBSignature(cls,@selector(layoutSubviews),"v",NULL) ||
     !JBSignature(cls,@selector(didMoveToWindow),"v",NULL) ||
     !JBSignature(cls,JBSel("numberOfActiveBars"),"q",NULL) ||
     !JBSignature(cls,JBSel("numberOfBars"),"q",NULL)) {
   JBLog("sig install: %s rejected layout=%d window=%d active=%d bars=%d",names[i],
     JBSignature(cls,@selector(layoutSubviews),"v",NULL),
     JBSignature(cls,@selector(didMoveToWindow),"v",NULL),
     JBSignature(cls,JBSel("numberOfActiveBars"),"q",NULL),
     JBSignature(cls,JBSel("numberOfBars"),"q",NULL));
   continue;
  }
  JBSigHooks[i].cls=cls;
  JBLog("sig install: hooked %s",names[i]);
  JBSwap(cls,@selector(layoutSubviews),i?(IMP)JBSigLayout1:(IMP)JBSigLayout0,&JBSigHooks[i].layout);
  JBSwap(cls,@selector(didMoveToWindow),i?(IMP)JBSigWindow1:(IMP)JBSigWindow0,&JBSigHooks[i].window);
  if(JBSignature(cls,JBSel("setNumberOfActiveBars:"),"v","q"))
   JBSwap(cls,JBSel("setNumberOfActiveBars:"),i?(IMP)JBSigActive1:(IMP)JBSigActive0,&JBSigHooks[i].active);
  if(JBSignature(cls,@selector(traitCollectionDidChange:),"v","@"))
   JBSwap(cls,@selector(traitCollectionDidChange:),i?(IMP)JBSigTraits1:(IMP)JBSigTraits0,&JBSigHooks[i].traits);
 }
 /* 1.0.37：iOS17+ ST 状态栏信号类（与旧 _UIStatusBar 体系平行、互不重叠）。 */
 JBSigInstallST();
}

/* ============================================================================
 * 1.0.34 蜂窝图标替换子系统（5G/4G/LTE 网络制式文字徽章，25 款）
 *
 * 与信号图标同构：hook 状态栏网络类型文字视图 → 读当前制式文本做严格守卫 →
 * 隐藏原生文字（递归子 layer + host 自身 textColor 置透明双保险）→ 加 CALayer
 * container，contents 放 JBCellularDraw 位图。关键差异：
 *  1) host 是小尺寸文字视图（约 29x9pt），徽章横向 120x64，外扩必须克制，
 *     不伸向相邻的信号 / WiFi / 电池；
 *  2) 兜底类 _UIStatusBarStringView 被时间 / 运营商 / 网络类型共用，必须按文本
 *     精确匹配 5G/4G/LTE/5GA，不匹配一律恢复原生，避免误伤；
 *  3) 切网络只改文本，layout 时比对文本签名，变化即重建位图；
 *  4) 专用类名 _UIStatusBarCellularNetworkTypeView 未经真机证实，首包带诊断 dump。
 * ==========================================================================*/
static BOOL JBCellEnabled=NO;
static int JBCellShape=0;
static double JBCellScale=1.0;
static NSHashTable<UIView *> *JBCellHosts;
static char JBCellStateKey;
static char JBCellCallKey;
static char JBCellTextSigKey;
static char JBCellDumpKey;
static NSString *JBCellContainerKey;
static NSString *JBCellSnapshotsKey;
static NSString *JBCellSuppressedKey;
static NSString *JBCellScaleKey;
static NSString *JBCellSelfColorKey;

static void JBCellKeysInit(void) {
 if(JBCellContainerKey) return;
 JBCellContainerKey=JBStr("cellContainer");
 JBCellSnapshotsKey=JBStr("cellSnapshots");
 JBCellSuppressedKey=JBStr("cellSuppressed");
 JBCellScaleKey=JBStr("cellScale");
 JBCellSelfColorKey=JBStr("cellSelfColor");
}

/* 启动时 dump 状态栏里所有与网络类型 / 通用文字相关的类，确认真机类名与方法。 */
static void JBCellLogClasses(void) {
 int count=objc_getClassList(NULL,0);
 if(count<=0) return;
 Class *classes=(Class *)malloc(sizeof(Class)*(size_t)count);
 if(!classes) return;
 count=objc_getClassList(classes,count);
 for(int i=0;i<count;i++) {
  Class cls=classes[i]; const char *name=class_getName(cls);
  if(!name) continue;
  if(!(strstr(name,"CellularNetwork")||strstr(name,"NetworkType")||
       strstr(name,"StatusBarString")||strstr(name,"StatusBarCellular"))) continue;
  Class super=class_getSuperclass(cls);
  BOOL view=super && [cls isSubclassOfClass:UIView.class];
  BOOL layout=class_getInstanceMethod(cls,@selector(layoutSubviews))!=NULL;
  BOOL text=class_getInstanceMethod(cls,@selector(text))!=NULL;
  BOOL setText=class_getInstanceMethod(cls,@selector(setText:))!=NULL;
  BOOL attr=class_getInstanceMethod(cls,@selector(attributedText))!=NULL;
  JBLog("cellclass %s view=%d layout=%d text=%d setText=%d attr=%d super=%s",
        name,view,layout,text,setText,attr,super?class_getName(super):"-");
 }
 free(classes);
}

/* 只读当前节点自身的文字（dump 用，不递归，避免 O(n^2)）。 */
static NSString *JBCellSimpleText(UIView *v) {
 if(!v) return nil;
 if([v isKindOfClass:[UILabel class]]) return ((UILabel *)v).text;
 if([v respondsToSelector:@selector(text)]) {
  id t=((id(*)(id,SEL))objc_msgSend)(v,@selector(text));
  if([t isKindOfClass:[NSString class]]) return (NSString *)t;
 }
 return nil;
}

/* 从 host 自身或其子视图树读取当前网络制式文本（UILabel.text / 任意 text getter），
 * 找到第一个非空字符串即返回（ARC 下 autoreleased）。 */
static NSString *JBCellReadText(UIView *host) {
 if(!host) return nil;
 SEL selfSels[3]={@selector(text),@selector(string),@selector(attributedText)};
 for(unsigned i=0;i<3;i++) {
  SEL sel=selfSels[i];
  if(![host respondsToSelector:sel]) continue;
  id v=((id(*)(id,SEL))objc_msgSend)(host,sel);
  if([v isKindOfClass:[NSString class]]) {
   NSString *s=(NSString *)v;
   if(s.length>0) return s;
  } else if([v isKindOfClass:[NSAttributedString class]]) {
   NSString *s=((NSAttributedString *)v).string;
   if(s.length>0) return s;
  }
 }
 NSMutableArray *stack=[NSMutableArray arrayWithObject:host];
 while(stack.count) {
  UIView *v=stack.lastObject;
  [stack removeLastObject];
  if(v!=host) {
   if([v isKindOfClass:[UILabel class]]) {
    NSString *t=((UILabel *)v).text;
    if(t.length>0) return t;
   }
   if([v respondsToSelector:@selector(text)]) {
    id t=((id(*)(id,SEL))objc_msgSend)(v,@selector(text));
    if([t isKindOfClass:[NSString class]] && [(NSString *)t length]>0) return (NSString *)t;
   }
  }
  for(UIView *sub in v.subviews) [stack addObject:sub];
 }
 return nil;
}

/* 把系统文本规范化为我们支持的制式短串；不匹配返回 nil。
 * 接受 5G/4G/LTE/5GA/5G-A/3G/2G（去空格、大写、去连字符）。 */
static NSString *JBCellNormalize(NSString *raw) {
 if(!raw || raw.length==0) return nil;
 NSString *s=[raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
 s=[s uppercaseString];
 s=[s stringByReplacingOccurrencesOfString:JBStr(" ") withString:JBStr("")];
 s=[s stringByReplacingOccurrencesOfString:JBStr("-") withString:JBStr("")];
 if([s isEqualToString:JBStr("5G")]) return JBStr("5G");
 if([s isEqualToString:JBStr("4G")]) return JBStr("4G");
 if([s isEqualToString:JBStr("LTE")]) return JBStr("LTE");
 if([s isEqualToString:JBStr("5GA")]) return JBStr("5GA");
 if([s isEqualToString:JBStr("3G")]) return JBStr("3G");
 if([s isEqualToString:JBStr("2G")]) return JBStr("2G");
 /* 宽松包含兜底：仅短文本，顺序 5GA→5G→4G→LTE→3G→2G（"4G LTE" 优先判 4G） */
 if(s.length<=6) {
  if([s containsString:JBStr("5GA")]) return JBStr("5GA");
  if([s containsString:JBStr("5G")]) return JBStr("5G");
  if([s containsString:JBStr("4G")]) return JBStr("4G");
  if([s containsString:JBStr("LTE")]) return JBStr("LTE");
  if([s containsString:JBStr("3G")]) return JBStr("3G");
  if([s containsString:JBStr("2G")]) return JBStr("2G");
 }
 return nil;
}

/* 1.0.33 角色判断：网络类型专用容器（徽章整体）/ 通用状态文字 label（兜底）。
 * 旧 _UIStatusBar 与 iOS17 STUIStatusBar 两套平行类树都覆盖。 */
static BOOL JBCellIsNetworkContainer(UIView *v) {
 if(!v) return NO;
 const char *n=object_getClassName(v);
 return n && strstr(n,"CellularNetworkTypeView")!=NULL;
}
static BOOL JBCellIsStatusStringView(UIView *v) {
 if(!v) return NO;
 const char *n=object_getClassName(v);
 return n && strstr(n,"StatusBarStringView")!=NULL;
}
/* 通用文字 label 的祖先链上若已有网络类型专用容器，说明容器会统一绘制徽章，
 * 文字 host 必须跳过，避免容器 + 内部文字各画一个造成重影。父子 / 兄弟两种层级
 * 都兼容：若文字与容器是兄弟（文字挂在 ForegroundView 下），则无容器祖先，
 * 文字 label 走兜底自绘；若文字在容器子树内，容器递归读文本并统一绘制。 */
static BOOL JBCellHasNetworkContainerAncestor(UIView *v) {
 UIView *p=v.superview;
 int guard=0;
 while(p && guard<12) {
  if(JBCellIsNetworkContainer(p)) return YES;
  p=p.superview;
  guard++;
 }
 return NO;
}

/* 递归隐藏 host 上除我们 container 外的所有原生子层，快照 opacity 供恢复。 */
static void JBCellHideTree(CALayer *layer,CALayer *container,NSMapTable *snap) {
 for(CALayer *sub in layer.sublayers) {
  if(sub==container) continue;
  [snap setObject:@(sub.opacity) forKey:sub];
  sub.opacity=0.0f;
  JBCellHideTree(sub,container,snap);
 }
}
static void JBCellReveal(NSMutableDictionary *state) {
 if(!state || ![state[JBCellSuppressedKey] boolValue]) return;
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 ((CALayer *)state[JBCellContainerKey]).hidden=YES;
 NSMapTable *snap=state[JBCellSnapshotsKey];
 for(CALayer *layer in snap.keyEnumerator) {
  NSNumber *opacity=[snap objectForKey:layer];
  if(layer && opacity) layer.opacity=opacity.floatValue;
 }
 state[JBCellSuppressedKey]=@NO;
 [CATransaction commit];
}
static void JBCellRestore(UIView *host) {
 JBCellKeysInit();
 NSMutableDictionary *state=objc_getAssociatedObject(host,&JBCellStateKey);
 if(!state) return;
 JBCellReveal(state);
 /* 恢复 host 自身文字颜色（host 本身就是 label、文字直接画在自己 layer 的情况） */
 UIColor *orig=state[JBCellSelfColorKey];
 if(orig && [host respondsToSelector:@selector(setTextColor:)]) {
  ((void(*)(id,SEL,UIColor*))objc_msgSend)(host,@selector(setTextColor:),orig);
 }
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 [((CALayer *)state[JBCellContainerKey]) removeFromSuperlayer];
 [CATransaction commit];
 objc_setAssociatedObject(host,&JBCellStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL JBCellBeginNative(UIView *host) {
 if(!NSThread.isMainThread) return NO;
 NSUInteger depth=[(NSNumber *)objc_getAssociatedObject(host,&JBCellCallKey) unsignedIntegerValue];
 [JBCellHosts addObject:host];
 if(depth==0) JBCellReveal(objc_getAssociatedObject(host,&JBCellStateKey));
 objc_setAssociatedObject(host,&JBCellCallKey,@(depth+1),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 return YES;
}
static void JBCellApply(UIView *host);
static void JBCellApplyRetainedAdapter(void *context) {
 UIView *host=(__bridge_transfer UIView *)context;
 if(host) JBCellApply(host);
}
static void JBCellUpdate(UIView *host) {
 if(NSThread.isMainThread) JBCellApply(host);
 else dispatch_async_f(dispatch_get_main_queue(),(void *)CFBridgingRetain(host),JBCellApplyRetainedAdapter);
}
static void JBCellEndNative(UIView *host,BOOL tracked,BOOL completed) {
 NSUInteger depth=[(NSNumber *)objc_getAssociatedObject(host,&JBCellCallKey) unsignedIntegerValue];
 if(tracked && depth) {
  depth--;
  if(depth) {objc_setAssociatedObject(host,&JBCellCallKey,@(depth),OBJC_ASSOCIATION_RETAIN_NONATOMIC);return;}
  objc_setAssociatedObject(host,&JBCellCallKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 if(completed) JBCellUpdate(host);
 else if(NSThread.isMainThread) JBCellRestore(host);
}

/* 首次 / 子树结构变化时 dump 一次，供真机校准类名与文字所在层级。 */
static void JBCellDumpNode(UIView *v,int depth) {
 if(!v || depth>5) return;
 NSString *t=JBCellSimpleText(v);
 JBLog("celldump d%d %s frame=(%.1f,%.1f %.1fx%.1f) hidden=%d alpha=%.2f text=%s",
       depth,class_getName(v.class),v.frame.origin.x,v.frame.origin.y,
       v.frame.size.width,v.frame.size.height,v.hidden?1:0,v.alpha,(t?:JBStr("-")).UTF8String);
 for(UIView *sub in v.subviews) JBCellDumpNode(sub,depth+1);
}
static void JBCellDumpTree(UIView *host) {
 char sigBuf[2048];
 size_t off=0;
 NSMutableArray *stack=[NSMutableArray arrayWithObject:host];
 while(stack.count) {
  UIView *v=stack.lastObject;
  [stack removeLastObject];
  NSString *t=JBCellSimpleText(v);
  size_t remain=sizeof(sigBuf)-off;
  int n=snprintf(sigBuf+off,remain,"%s|%.1f,%.1f,%.1f,%.1f|%d,%.2f|%s|",
    class_getName(v.class),v.frame.origin.x,v.frame.origin.y,v.frame.size.width,v.frame.size.height,
    v.hidden?1:0,v.alpha,t?t.UTF8String:"-");
  if(n<0) break;
  size_t written=(size_t)n;
  if(written>=remain) written=remain-1;
  off+=written;
  if(off>=sizeof(sigBuf)-1) break;
  for(UIView *sub in v.subviews) [stack addObject:sub];
 }
 NSString *sig=JBStr(sigBuf);
 NSString *last=objc_getAssociatedObject(host,&JBCellDumpKey);
 if(last && [last isEqualToString:sig]) return;
 objc_setAssociatedObject(host,&JBCellDumpKey,sig,OBJC_ASSOCIATION_COPY_NONATOMIC);
 JBLog("celldump begin cls=%s bounds=%.1fx%.1f",class_getName(host.class),
       host.bounds.size.width,host.bounds.size.height);
 JBCellDumpNode(host,0);
}

static void JBCellApply(UIView *host) {
 if(![NSThread isMainThread]) return;
 JBCellKeysInit();
 [JBCellHosts addObject:host];
 JBDuoCollectCell(host);
 if([(NSNumber *)objc_getAssociatedObject(host,&JBCellCallKey) unsignedIntegerValue]) return;
 NSString *logName=NSStringFromClass(host.class);
 Class cellSup=class_getSuperclass(host.class);
 NSString *cellSupName=cellSup?NSStringFromClass(cellSup):JBStr("-");
 UIView *cellSV=host.superview;
 NSString *cellSVName=cellSV?NSStringFromClass(cellSV.class):JBStr("-");
 CGAffineTransform cellTF=host.layer.affineTransform;
 NSString *rawText=JBCellReadText(host);
 NSString *net=JBCellNormalize(rawText);
 if(JBShouldLog([JBStr("cellenter/") stringByAppendingString:logName],12))
  JBLog("cell apply %s super=%s enabled=%d window=%d statusbar=%d sv=%s bounds=%.1fx%.1f@(%.1f,%.1f) tf=%.3f,%.3f text=%s net=%s",
        object_getClassName(host),cellSupName.UTF8String,JBCellEnabled,host.window!=nil,JBIsStatusBar(host),
        cellSVName.UTF8String,CGRectGetWidth(host.bounds),CGRectGetHeight(host.bounds),
        host.bounds.origin.x,host.bounds.origin.y,cellTF.a,cellTF.d,
        (rawText?:JBStr("-")).UTF8String,(net?:JBStr("-")).UTF8String);
 if(!JBCellEnabled) {
  if(JBShouldLog([JBStr("cellskip/") stringByAppendingString:logName],12))
   JBLog("cell skip %s reason=disabled",object_getClassName(host));
  JBCellRestore(host);
  return;
 }
 if(!host.window || !JBIsStatusBar(host)) {
  JBCellRestore(host);
  return;
 }
 /* 文本守卫：通用 _UIStatusBarStringView 被时间 / 运营商共用，非网络制式一律恢复原生 */
 if(!net) {
  if(JBShouldLog([JBStr("celltext/") stringByAppendingString:logName],12))
   JBLog("cell skip %s reason=text-not-network raw=%s",object_getClassName(host),(rawText?:JBStr("-")).UTF8String);
  JBCellRestore(host);
  return;
 }
 /* 父子去重：通用文字 label 位于专用网络类型容器内时由容器统一绘制，跳过文字 host，
  * 防止容器与内部文字叠加出双徽章；无容器祖先的通用文字（旧系统 / 兄弟层级）仍自绘。 */
 if(JBCellIsStatusStringView(host) && JBCellHasNetworkContainerAncestor(host)) {
  if(JBShouldLog([JBStr("cellparent/") stringByAppendingString:logName],12))
   JBLog("cell skip %s reason=inside-network-container",object_getClassName(host));
  JBCellRestore(host);
  return;
 }
 /* 可见性 / 尺寸守卫：隐藏、透明、异常尺寸不画，避免过渡态 / 离屏残留 */
 double hostW=CGRectGetWidth(host.bounds),hostH=CGRectGetHeight(host.bounds);
 if(host.hidden || host.alpha<0.05 || hostW<2.0 || hostH<2.0 || hostW>90.0 || hostH>40.0) {
  if(JBShouldLog([JBStr("cellvis/") stringByAppendingString:logName],12))
   JBLog("cell skip %s reason=visibility hidden=%d alpha=%.2f bounds=%.1fx%.1f",
         object_getClassName(host),host.hidden?1:0,host.alpha,hostW,hostH);
  JBCellRestore(host);
  return;
 }
 /* 首次 / 结构变化 dump 子树，供真机校准类名与文字所在层级 */
 JBCellDumpTree(host);

 int cellStyle=JBCellShape;
 double sc=JBPixelScale();
 /* 克制几何：徽章设计盒 120x64（比例 1.875）。以 host 有效高度为基准定目标高，
  * 宽度按比例并保证覆盖 host 文字宽；整体 clamp 到小尺寸区间，绝不伸向相邻电池/WiFi。 */
 double effH=hostH*fabs(cellTF.d);
 double targetH=effH*2.0;
 if(targetH<15.0) targetH=15.0;
 if(targetH>22.0) targetH=22.0;
 double targetW=targetH*(120.0/64.0);
 double coverW=hostW*1.06;
 if(targetW<coverW) targetW=coverW;
 if(targetW<28.0) targetW=28.0;
 if(targetW>54.0) targetW=54.0;
 double frameW=JBSnap(targetW,sc);
 double frameH=JBSnap(frameW*(64.0/120.0),sc);
 if(frameH<12.0) frameH=JBSnap(12.0,sc);

 /* 文字 + 几何 + 样式 + 缩放 + 像素 签名：切网络 / 改设置才重建位图 */
 char sigBuf[192];
 snprintf(sigBuf,sizeof(sigBuf),"%s|%d|%.2f,%.2f|%.2f|%.2f|%.2f,%.2f",
          net.UTF8String?net.UTF8String:"5G",cellStyle,frameW,frameH,JBCellScale,sc,JBCellOffX,JBCellOffY);
 NSString *sig=JBStr(sigBuf);
 NSString *lastSig=objc_getAssociatedObject(host,&JBCellTextSigKey);
 BOOL same=(lastSig && [lastSig isEqualToString:sig]);

 NSMutableDictionary *state=objc_getAssociatedObject(host,&JBCellStateKey);
 BOOL created=NO;
 if(!state) {
  created=YES;
  state=[NSMutableDictionary dictionary];
  state[JBCellSnapshotsKey]=[NSMapTable weakToStrongObjectsMapTable];
  CALayer *container=[CALayer layer];
  container.name=JBStr("JiboCellularIcon");
  container.zPosition=10;
  CALayer *scaleLayer=[CALayer layer];
  scaleLayer.name=JBStr("JiboCellularScale");
  [container addSublayer:scaleLayer];
  [host.layer addSublayer:container];
  state[JBCellContainerKey]=container;
  state[JBCellScaleKey]=scaleLayer;
  objc_setAssociatedObject(host,&JBCellStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 CALayer *container=state[JBCellContainerKey];
 CALayer *scaleLayer=state[JBCellScaleKey];
 /* 挂载自愈：App 切换 / 系统重建子 layer 后重新挂回 host.layer */
 if(container && container.superlayer!=host.layer) [host.layer addSublayer:container];
 if(scaleLayer && scaleLayer.superlayer!=container) [container addSublayer:scaleLayer];
 if(container) {container.hidden=NO;container.opacity=1.0f;}
 if(scaleLayer) scaleLayer.hidden=NO;

 JBCellReveal(state);
 NSMapTable *snap=state[JBCellSnapshotsKey];
 [snap removeAllObjects];
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 JBCellHideTree(host.layer,container,snap);
 state[JBCellSuppressedKey]=@YES;
 container.hidden=NO;
 /* host 自身若是 label（文字直接画在自己 layer，隐藏子 layer 无效），额外把自身
  * 文字颜色置透明；原颜色存 state，Restore 时恢复。 */
 if([host respondsToSelector:@selector(setTextColor:)] &&
    [host respondsToSelector:@selector(textColor)]) {
  UIColor *orig=state[JBCellSelfColorKey];
  if(!orig) {
   UIColor *cur=((UIColor*(*)(id,SEL))objc_msgSend)(host,@selector(textColor));
   if(cur) {state[JBCellSelfColorKey]=cur;orig=cur;}
  }
  if(orig) ((void(*)(id,SEL,UIColor*))objc_msgSend)(host,@selector(setTextColor:),[UIColor clearColor]);
 }

 if(!same || created) {
  container.anchorPoint=CGPointMake(0.5,0.5);
  container.bounds=CGRectMake(0,0,frameW,frameH);
  container.position=CGPointMake(CGRectGetMidX(host.bounds)+JBCellOffX,CGRectGetMidY(host.bounds)+JBCellOffY);
  if(scaleLayer) {
   scaleLayer.bounds=CGRectMake(0,0,frameW,frameH);
   scaleLayer.position=CGPointMake(frameW*0.5,frameH*0.5);
   CGFloat ss=(CGFloat)JBCellScale;
   if(!(ss>0.0)||!isfinite((double)ss)) ss=1.0;
   if(ss<0.5) ss=0.5;
   if(ss>1.3) ss=1.3;
   scaleLayer.transform=CATransform3DMakeScale(ss,ss,1.0);
  }
  const char *netC=net.UTF8String;
  if(!netC || !*netC) netC="5G";
  CGImageRef img=JBCellularCreateImage(cellStyle,netC,frameW,frameH,sc);
  if(img && scaleLayer) {
   scaleLayer.contents=(__bridge id)img;
   scaleLayer.contentsScale=sc;
   CGImageRelease(img);
   objc_setAssociatedObject(host,&JBCellTextSigKey,sig,OBJC_ASSOCIATION_COPY_NONATOMIC);
   JBLog("cell draw cls=%s net=%s bounds=%.1fx%.1f frame=%.1fx%.1f style=%d scale=%.2f created=%d -> draw",
         object_getClassName(host),netC,hostW,hostH,frameW,frameH,cellStyle,JBCellScale,created);
  } else {
   JBCellReveal(state); /* 出图失败：恢复原生，避免空白；不记录签名以便下次重试 */
   JBLog("cell draw FAIL cls=%s net=%s frame=%.1fx%.1f",object_getClassName(host),netC,frameW,frameH);
  }
 }
 [CATransaction commit];
}

typedef struct {Class cls; _Atomic(IMP) layout,window;} JBCellHook;
#define JB_CELL_HOOK_MAX 4
static JBCellHook JBCellHooks[JB_CELL_HOOK_MAX];

static void JBCellRunVoid(UIView *s,SEL c,_Atomic(IMP)*slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBCellBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL))original)(s,c);completed=YES;}
 @finally {JBCellEndNative(s,tracked,completed);}
}
static void JBCellLayout0(UIView *s,SEL c){JBCellRunVoid(s,c,&JBCellHooks[0].layout);}
static void JBCellLayout1(UIView *s,SEL c){JBCellRunVoid(s,c,&JBCellHooks[1].layout);}
static void JBCellLayout2(UIView *s,SEL c){JBCellRunVoid(s,c,&JBCellHooks[2].layout);}
static void JBCellLayout3(UIView *s,SEL c){JBCellRunVoid(s,c,&JBCellHooks[3].layout);}
static void JBCellWindow0(UIView *s,SEL c){JBCellRunVoid(s,c,&JBCellHooks[0].window);}
static void JBCellWindow1(UIView *s,SEL c){JBCellRunVoid(s,c,&JBCellHooks[1].window);}
static void JBCellWindow2(UIView *s,SEL c){JBCellRunVoid(s,c,&JBCellHooks[2].window);}
static void JBCellWindow3(UIView *s,SEL c){JBCellRunVoid(s,c,&JBCellHooks[3].window);}
/* 每槽独立 trampoline（固定取本槽 original），与信号 ST hook 同一已验证范式，
 * 避免继承链上按 self 反查槽位形成递归。 */
static IMP const JBCellLayoutImp[JB_CELL_HOOK_MAX]={(IMP)JBCellLayout0,(IMP)JBCellLayout1,(IMP)JBCellLayout2,(IMP)JBCellLayout3};
static IMP const JBCellWindowImp[JB_CELL_HOOK_MAX]={(IMP)JBCellWindow0,(IMP)JBCellWindow1,(IMP)JBCellWindow2,(IMP)JBCellWindow3};

static void JBCellInstall(void) {
 /* 1.0.33：补 iOS17 ST 平行类树。真机 15pm/17.1 日志证实状态栏实际使用
  * STUIStatusBarCellularNetworkTypeView（网络类型容器，UIView 子类，无 text 方法，
  * 内部递归读 STUIStatusBarStringView 的 5G/4G/LTE）与 STUIStatusBarStringView
  * （UILabel 子类）；旧 _UIStatusBar 两类虽 hook 成功但在 iOS17 不触发 layout，
  * 导致 JBCellHosts 恒 0、蜂窝不显示。4 类两两无继承，各自独立槽位。 */
 static const char *names[]={
  "_UIStatusBarCellularNetworkTypeView",
  "_UIStatusBarStringView",
  "STUIStatusBarCellularNetworkTypeView",
  "STUIStatusBarStringView"
 };
 for(unsigned i=0;i<sizeof(names)/sizeof(names[0]);i++) {
  if(JBCellHooks[i].cls) continue;
  Class cls=objc_getClass(names[i]);
  if(!cls || ![cls isSubclassOfClass:UIView.class]) {JBLog("cell install: candidate %s missing",names[i]);continue;}
  BOOL related=NO;
  for(unsigned j=0;j<JB_CELL_HOOK_MAX;j++) if(JBCellHooks[j].cls &&
      ([cls isSubclassOfClass:JBCellHooks[j].cls] || [JBCellHooks[j].cls isSubclassOfClass:cls])) related=YES;
  if(related) {JBLog("cell install: %s related to hooked, skip",names[i]);continue;}
  if(!JBSignature(cls,@selector(layoutSubviews),"v",NULL) ||
     !JBSignature(cls,@selector(didMoveToWindow),"v",NULL)) {
   JBLog("cell install: %s rejected layout=%d window=%d",names[i],
     JBSignature(cls,@selector(layoutSubviews),"v",NULL),
     JBSignature(cls,@selector(didMoveToWindow),"v",NULL));
   continue;
  }
  JBCellHooks[i].cls=cls;
  JBLog("cell install: hooked %s",names[i]);
  JBSwap(cls,@selector(layoutSubviews),JBCellLayoutImp[i],&JBCellHooks[i].layout);
  JBSwap(cls,@selector(didMoveToWindow),JBCellWindowImp[i],&JBCellHooks[i].window);
 }
}

/* ============================================================================
 * 1.0.40 WiFi 图标替换子系统（25 款主题，5 套 × 5 款，随真实信号强度点亮）
 *
 * 与信号图标同构：hook 状态栏 WiFi 信号视图（旧 _UIStatusBarWifiSignalView 与
 * iOS17 STUIStatusBarWifiSignalView 两套平行类树）→ 读 numberOfActiveBars /
 * numberOfBars（夹到 0..3）→ 递归隐藏原生子 layer → 加 CALayer container 放
 * JBWifiDraw 位图。关键安全点：
 *  1) 只 hook WiFi 具体类，绝不 hook 通用基类 _UIStatusBarSignalView /
 *     STUIStatusBarSignalView（蜂窝信号也继承它们，hook 基类会误伤蜂窝）；
 *  2) JBWifApply 强制类名含 "Wifi"，否则恢复原生返回；
 *  3) 信号子系统 JBSigApply 入口另有 Wifi 类名排除，双保险；
 *  4) 旧树 WiFi 继承关系未经真机证实，首包带类名 / bars / 子树诊断 dump。
 * ==========================================================================*/
static BOOL JBWifEnabled=NO;
static int JBWifShape=0;
static double JBWifScale=1.0;
static double JBWifOffX=0.0, JBWifOffY=0.0;
static NSHashTable<UIView *> *JBWifHosts;
static char JBWifStateKey;
static char JBWifCallKey;
static char JBWifSigKey;
static char JBWifDumpKey;
static NSString *JBWifContainerKey;
static NSString *JBWifSnapshotsKey;
static NSString *JBWifSuppressedKey;
static NSString *JBWifScaleKey;

static void JBWifKeysInit(void) {
 if(JBWifContainerKey) return;
 JBWifContainerKey=JBStr("wifiContainer");
 JBWifSnapshotsKey=JBStr("wifiSnapshots");
 JBWifSuppressedKey=JBStr("wifiSuppressed");
 JBWifScaleKey=JBStr("wifiScale");
}

/* 启动 dump 状态栏里所有 WiFi / 信号基类，确认真机类名、继承与 bars 方法。 */
static void JBWifLogClasses(void) {
 int count=objc_getClassList(NULL,0);
 if(count<=0) return;
 Class *classes=(Class *)malloc(sizeof(Class)*(size_t)count);
 if(!classes) return;
 count=objc_getClassList(classes,count);
 for(int i=0;i<count;i++) {
  Class cls=classes[i]; const char *name=class_getName(cls);
  if(!name) continue;
  if(!(strstr(name,"Wifi")||strstr(name,"WiFi")||strstr(name,"StatusBarSignal"))) continue;
  Class sup=class_getSuperclass(cls);
  BOOL view=sup && [cls isSubclassOfClass:UIView.class];
  BOOL layout=class_getInstanceMethod(cls,@selector(layoutSubviews))!=NULL;
  BOOL active=class_getInstanceMethod(cls,JBSel("numberOfActiveBars"))!=NULL;
  BOOL bars=class_getInstanceMethod(cls,JBSel("numberOfBars"))!=NULL;
  BOOL setActive=class_getInstanceMethod(cls,JBSel("setNumberOfActiveBars:"))!=NULL;
  JBLog("wificlass %s view=%d layout=%d active=%d bars=%d setActive=%d super=%s",
        name,view,layout,active,bars,setActive,sup?class_getName(sup):"-");
 }
 free(classes);
}

/* 递归隐藏 host 上除我们 container 外的所有原生子层，快照 opacity 供恢复。 */
static void JBWifHideTree(CALayer *layer,CALayer *container,NSMapTable *snap) {
 for(CALayer *sub in layer.sublayers) {
  if(sub==container) continue;
  [snap setObject:@(sub.opacity) forKey:sub];
  sub.opacity=0.0f;
  JBWifHideTree(sub,container,snap);
 }
}
static void JBWifReveal(NSMutableDictionary *state) {
 if(!state || ![state[JBWifSuppressedKey] boolValue]) return;
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 ((CALayer *)state[JBWifContainerKey]).hidden=YES;
 NSMapTable *snap=state[JBWifSnapshotsKey];
 for(CALayer *layer in snap.keyEnumerator) {
  NSNumber *opacity=[snap objectForKey:layer];
  if(layer && opacity) layer.opacity=opacity.floatValue;
 }
 state[JBWifSuppressedKey]=@NO;
 [CATransaction commit];
}
static void JBWifRestore(UIView *host) {
 JBWifKeysInit();
 NSMutableDictionary *state=objc_getAssociatedObject(host,&JBWifStateKey);
 if(!state) return;
 JBWifReveal(state);
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 [((CALayer *)state[JBWifContainerKey]) removeFromSuperlayer];
 [CATransaction commit];
 objc_setAssociatedObject(host,&JBWifStateKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL JBWifBeginNative(UIView *host) {
 if(!NSThread.isMainThread) return NO;
 NSUInteger depth=[(NSNumber *)objc_getAssociatedObject(host,&JBWifCallKey) unsignedIntegerValue];
 [JBWifHosts addObject:host];
 if(depth==0) JBWifReveal(objc_getAssociatedObject(host,&JBWifStateKey));
 objc_setAssociatedObject(host,&JBWifCallKey,@(depth+1),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 return YES;
}
static void JBWifApply(UIView *host);
static void JBWifApplyRetainedAdapter(void *context) {
 UIView *host=(__bridge_transfer UIView *)context;
 if(host) JBWifApply(host);
}
static void JBWifUpdate(UIView *host) {
 if(NSThread.isMainThread) JBWifApply(host);
 else dispatch_async_f(dispatch_get_main_queue(),(void *)CFBridgingRetain(host),JBWifApplyRetainedAdapter);
}
static void JBWifEndNative(UIView *host,BOOL tracked,BOOL completed) {
 NSUInteger depth=[(NSNumber *)objc_getAssociatedObject(host,&JBWifCallKey) unsignedIntegerValue];
 if(tracked && depth) {
  depth--;
  if(depth) {objc_setAssociatedObject(host,&JBWifCallKey,@(depth),OBJC_ASSOCIATION_RETAIN_NONATOMIC);return;}
  objc_setAssociatedObject(host,&JBWifCallKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 if(completed) JBWifUpdate(host);
 else if(NSThread.isMainThread) JBWifRestore(host);
}

/* 首次 / 子树结构变化时 dump 一次，供真机校准 WiFi 视图层级与 host 自身 contents。 */
static void JBWifDumpNode(UIView *v,int depth) {
 if(!v || depth>5) return;
 CALayer *l=v.layer;
 JBLog("wifidump d%d %s frame=(%.1f,%.1f %.1fx%.1f) hidden=%d alpha=%.2f sublayers=%lu contents=%d",
       depth,class_getName(v.class),v.frame.origin.x,v.frame.origin.y,
       v.frame.size.width,v.frame.size.height,v.hidden?1:0,v.alpha,
       (unsigned long)l.sublayers.count,l.contents!=NULL);
 for(UIView *sub in v.subviews) JBWifDumpNode(sub,depth+1);
}
static void JBWifDumpTree(UIView *host) {
 char sigBuf[2048];
 size_t off=0;
 NSMutableArray *stack=[NSMutableArray arrayWithObject:host];
 while(stack.count) {
  UIView *v=stack.lastObject;
  [stack removeLastObject];
  size_t remain=sizeof(sigBuf)-off;
  int n=snprintf(sigBuf+off,remain,"%s|%.1f,%.1f,%.1f,%.1f|%d,%.2f|%lu|%d|",
    class_getName(v.class),v.frame.origin.x,v.frame.origin.y,v.frame.size.width,v.frame.size.height,
    v.hidden?1:0,v.alpha,(unsigned long)v.layer.sublayers.count,v.layer.contents!=NULL);
  if(n<0) break;
  size_t written=(size_t)n;
  if(written>=remain) written=remain-1;
  off+=written;
  if(off>=sizeof(sigBuf)-1) break;
  for(UIView *sub in v.subviews) [stack addObject:sub];
 }
 NSString *sig=JBStr(sigBuf);
 NSString *last=objc_getAssociatedObject(host,&JBWifDumpKey);
 if(last && [last isEqualToString:sig]) return;
 objc_setAssociatedObject(host,&JBWifDumpKey,sig,OBJC_ASSOCIATION_COPY_NONATOMIC);
 JBLog("wifidump begin cls=%s bounds=%.1fx%.1f",class_getName(host.class),
       host.bounds.size.width,host.bounds.size.height);
 JBWifDumpNode(host,0);
}

static void JBWifApply(UIView *host) {
 if(![NSThread isMainThread]) return;
 JBWifKeysInit();
 const char *cn=object_getClassName(host);
 /* 严格类名守卫：只处理 WiFi 视图；任何非 Wifi 类（含误 hook 的基类）一律恢复。 */
 if(!cn || !strstr(cn,"Wifi")) {
  JBWifRestore(host);
  return;
 }
 [JBWifHosts addObject:host];
 JBDuoCollectWifi(host);
 if([(NSNumber *)objc_getAssociatedObject(host,&JBWifCallKey) unsignedIntegerValue]) return;
 NSString *logName=NSStringFromClass(host.class);
 Class wifSup=class_getSuperclass(host.class);
 NSString *wifSupName=wifSup?NSStringFromClass(wifSup):JBStr("-");
 UIView *wifSV=host.superview;
 NSString *wifSVName=wifSV?NSStringFromClass(wifSV.class):JBStr("-");
 CGAffineTransform wifTF=host.layer.affineTransform;
 if(JBShouldLog([JBStr("wifenter/") stringByAppendingString:logName],12))
  JBLog("wif apply %s super=%s enabled=%d window=%d statusbar=%d sv=%s bounds=%.1fx%.1f@(%.1f,%.1f) tf=%.3f,%.3f",
        cn,wifSupName.UTF8String,JBWifEnabled,host.window!=nil,JBIsStatusBar(host),
        wifSVName.UTF8String,CGRectGetWidth(host.bounds),CGRectGetHeight(host.bounds),
        host.bounds.origin.x,host.bounds.origin.y,wifTF.a,wifTF.d);
 if(!JBWifEnabled) {
  if(JBShouldLog([JBStr("wifskip/") stringByAppendingString:logName],12))
   JBLog("wif skip %s reason=disabled",cn);
  JBWifRestore(host);
  return;
 }
 if(!host.window || !JBIsStatusBar(host)) {
  JBWifRestore(host);
  return;
 }
 if(![host respondsToSelector:JBSel("numberOfActiveBars")] ||
    ![host respondsToSelector:JBSel("numberOfBars")]) {
  JBLog("wif skip %s reason=no-bars-selector",cn);
  JBWifRestore(host);
  return;
 }
 long long active=0,total=3;
 if(!JBSigReadBars(host,&active,&total)) { JBWifRestore(host); return; }
 if(total>3) total=3;
 if(active<0) active=0;
 if(active>total) active=total;
 double hostW=CGRectGetWidth(host.bounds),hostH=CGRectGetHeight(host.bounds);
 if(host.hidden || host.alpha<0.05 || hostW<2.0 || hostH<2.0 || hostW>60.0 || hostH>40.0) {
  if(JBShouldLog([JBStr("wifvis/") stringByAppendingString:logName],12))
   JBLog("wif skip %s reason=visibility hidden=%d alpha=%.2f bounds=%.1fx%.1f",
         cn,host.hidden?1:0,host.alpha,hostW,hostH);
  JBWifRestore(host);
  return;
 }
 JBWifDumpTree(host);

 int wifStyle=JBWifShape;
 double sc=JBPixelScale();
 /* 克制几何：设计盒 72x54（比例 1.333）。以 host 有效高度为基准定目标高，
  * 宽度按比例并保证覆盖 host 宽；clamp 到小尺寸区间，不伸向相邻信号 / 电池。 */
 double effH=hostH*fabs(wifTF.d);
 double targetH=effH*1.45;
 if(targetH<12.0) targetH=12.0;
 if(targetH>20.0) targetH=20.0;
 double targetW=targetH*(72.0/54.0);
 double coverW=hostW*1.18;
 if(targetW<coverW) targetW=coverW;
 if(targetW<16.0) targetW=16.0;
 if(targetW>32.0) targetW=32.0;
 double frameW=JBSnap(targetW,sc);
 double frameH=JBSnap(frameW*(54.0/72.0),sc);
 if(frameH<11.0) frameH=JBSnap(11.0,sc);

 /* 样式 + 强度 + 几何 + 缩放 + 像素 + 偏移 签名：切主题 / 强度 / 设置才重建位图 */
 char sigBuf[192];
 snprintf(sigBuf,sizeof(sigBuf),"%d|%lld,%lld|%.2f,%.2f|%.2f|%.2f|%.2f,%.2f",
          wifStyle,active,total,frameW,frameH,JBWifScale,sc,JBWifOffX,JBWifOffY);
 NSString *sig=JBStr(sigBuf);
 NSString *lastSig=objc_getAssociatedObject(host,&JBWifSigKey);
 BOOL same=(lastSig && [lastSig isEqualToString:sig]);

 NSMutableDictionary *state=objc_getAssociatedObject(host,&JBWifStateKey);
 BOOL created=NO;
 if(!state) {
  created=YES;
  state=[NSMutableDictionary dictionary];
  state[JBWifSnapshotsKey]=[NSMapTable weakToStrongObjectsMapTable];
  CALayer *container=[CALayer layer];
  container.name=JBStr("JiboWifiIcon");
  container.zPosition=10;
  CALayer *scaleLayer=[CALayer layer];
  scaleLayer.name=JBStr("JiboWifiScale");
  [container addSublayer:scaleLayer];
  [host.layer addSublayer:container];
  state[JBWifContainerKey]=container;
  state[JBWifScaleKey]=scaleLayer;
  objc_setAssociatedObject(host,&JBWifStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 CALayer *container=state[JBWifContainerKey];
 CALayer *scaleLayer=state[JBWifScaleKey];
 /* 挂载自愈：App 切换 / 系统重建子 layer 后重新挂回 host.layer */
 if(container && container.superlayer!=host.layer) [host.layer addSublayer:container];
 if(scaleLayer && scaleLayer.superlayer!=container) [container addSublayer:scaleLayer];
 if(container) {container.hidden=NO;container.opacity=1.0f;}
 if(scaleLayer) scaleLayer.hidden=NO;

 JBWifReveal(state);
 NSMapTable *snap=state[JBWifSnapshotsKey];
 [snap removeAllObjects];
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 JBWifHideTree(host.layer,container,snap);
 state[JBWifSuppressedKey]=@YES;
 container.hidden=NO;

 if(!same || created) {
  container.anchorPoint=CGPointMake(0.5,0.5);
  container.bounds=CGRectMake(0,0,frameW,frameH);
  container.position=CGPointMake(CGRectGetMidX(host.bounds)+JBWifOffX,CGRectGetMidY(host.bounds)+JBWifOffY);
  if(scaleLayer) {
   scaleLayer.bounds=CGRectMake(0,0,frameW,frameH);
   scaleLayer.position=CGPointMake(frameW*0.5,frameH*0.5);
   CGFloat ss=(CGFloat)JBWifScale;
   if(!(ss>0.0)||!isfinite((double)ss)) ss=1.0;
   if(ss<0.5) ss=0.5;
   if(ss>1.3) ss=1.3;
   scaleLayer.transform=CATransform3DMakeScale(ss,ss,1.0);
  }
  CGImageRef img=JBWifiCreateImage(wifStyle,(int)active,frameW,frameH,sc);
  if(img && scaleLayer) {
   scaleLayer.contents=(__bridge id)img;
   scaleLayer.contentsScale=sc;
   CGImageRelease(img);
   objc_setAssociatedObject(host,&JBWifSigKey,sig,OBJC_ASSOCIATION_COPY_NONATOMIC);
   JBLog("wif draw cls=%s active=%lld/%lld bounds=%.1fx%.1f frame=%.1fx%.1f style=%d scale=%.2f created=%d -> draw",
         cn,active,total,hostW,hostH,frameW,frameH,wifStyle,JBWifScale,created);
  } else {
   JBWifReveal(state); /* 出图失败：恢复原生，避免空白；不记录签名以便下次重试 */
   JBLog("wif draw FAIL cls=%s frame=%.1fx%.1f",cn,frameW,frameH);
  }
 }
 [CATransaction commit];
}

typedef struct {Class cls; _Atomic(IMP) layout,window,active,traits;} JBWifHook;
#define JB_WIF_HOOK_MAX 4
static JBWifHook JBWifHooks[JB_WIF_HOOK_MAX];

static void JBWifRunVoid(UIView *s,SEL c,_Atomic(IMP)*slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBWifBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL))original)(s,c);completed=YES;}
 @finally {JBWifEndNative(s,tracked,completed);}
}
static void JBWifRunBars(UIView *s,SEL c,long long v,_Atomic(IMP)*slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBWifBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL,long long))original)(s,c,v);completed=YES;}
 @finally {JBWifEndNative(s,tracked,completed);}
}
static void JBWifRunTraits(UIView *s,SEL c,UITraitCollection *v,_Atomic(IMP)*slot) {
 IMP original=atomic_load_explicit(slot,memory_order_acquire);
 if(!original) return;
 BOOL tracked=JBWifBeginNative(s),completed=NO;
 @try {((void(*)(id,SEL,id))original)(s,c,v);completed=YES;}
 @finally {JBWifEndNative(s,tracked,completed);}
}
static void JBWifLayout0(UIView *s,SEL c){JBWifRunVoid(s,c,&JBWifHooks[0].layout);}
static void JBWifLayout1(UIView *s,SEL c){JBWifRunVoid(s,c,&JBWifHooks[1].layout);}
static void JBWifLayout2(UIView *s,SEL c){JBWifRunVoid(s,c,&JBWifHooks[2].layout);}
static void JBWifLayout3(UIView *s,SEL c){JBWifRunVoid(s,c,&JBWifHooks[3].layout);}
static void JBWifWindow0(UIView *s,SEL c){JBWifRunVoid(s,c,&JBWifHooks[0].window);}
static void JBWifWindow1(UIView *s,SEL c){JBWifRunVoid(s,c,&JBWifHooks[1].window);}
static void JBWifWindow2(UIView *s,SEL c){JBWifRunVoid(s,c,&JBWifHooks[2].window);}
static void JBWifWindow3(UIView *s,SEL c){JBWifRunVoid(s,c,&JBWifHooks[3].window);}
static void JBWifActive0(UIView *s,SEL c,long long v){JBWifRunBars(s,c,v,&JBWifHooks[0].active);}
static void JBWifActive1(UIView *s,SEL c,long long v){JBWifRunBars(s,c,v,&JBWifHooks[1].active);}
static void JBWifActive2(UIView *s,SEL c,long long v){JBWifRunBars(s,c,v,&JBWifHooks[2].active);}
static void JBWifActive3(UIView *s,SEL c,long long v){JBWifRunBars(s,c,v,&JBWifHooks[3].active);}
static void JBWifTraits0(UIView *s,SEL c,UITraitCollection *v){JBWifRunTraits(s,c,v,&JBWifHooks[0].traits);}
static void JBWifTraits1(UIView *s,SEL c,UITraitCollection *v){JBWifRunTraits(s,c,v,&JBWifHooks[1].traits);}
static void JBWifTraits2(UIView *s,SEL c,UITraitCollection *v){JBWifRunTraits(s,c,v,&JBWifHooks[2].traits);}
static void JBWifTraits3(UIView *s,SEL c,UITraitCollection *v){JBWifRunTraits(s,c,v,&JBWifHooks[3].traits);}
/* 每槽独立 trampoline（固定取本槽 original），与信号 / 蜂窝同一已验证范式，
 * 避免继承链上按 self 反查槽位形成递归。 */
static IMP const JBWifLayoutImp[JB_WIF_HOOK_MAX]={(IMP)JBWifLayout0,(IMP)JBWifLayout1,(IMP)JBWifLayout2,(IMP)JBWifLayout3};
static IMP const JBWifWindowImp[JB_WIF_HOOK_MAX]={(IMP)JBWifWindow0,(IMP)JBWifWindow1,(IMP)JBWifWindow2,(IMP)JBWifWindow3};
static IMP const JBWifActiveImp[JB_WIF_HOOK_MAX]={(IMP)JBWifActive0,(IMP)JBWifActive1,(IMP)JBWifActive2,(IMP)JBWifActive3};
static IMP const JBWifTraitsImp[JB_WIF_HOOK_MAX]={(IMP)JBWifTraits0,(IMP)JBWifTraits1,(IMP)JBWifTraits2,(IMP)JBWifTraits3};

static void JBWifInstall(void) {
 /* 旧 _UIStatusBar 与 iOS17 STUIStatusBar 两套平行类树，各自独立槽位。
  * 只 hook WiFi 具体类，绝不 hook 通用 SignalView 基类（会误伤蜂窝信号）。 */
 static const char *names[]={
  "_UIStatusBarWifiSignalView",
  "STUIStatusBarWifiSignalView"
 };
 for(unsigned i=0;i<sizeof(names)/sizeof(names[0]);i++) {
  if(JBWifHooks[i].cls) continue;
  Class cls=objc_getClass(names[i]);
  if(!cls || ![cls isSubclassOfClass:UIView.class]) {JBLog("wif install: candidate %s missing",names[i]);continue;}
  BOOL related=NO;
  for(unsigned j=0;j<JB_WIF_HOOK_MAX;j++) if(JBWifHooks[j].cls &&
      ([cls isSubclassOfClass:JBWifHooks[j].cls] || [JBWifHooks[j].cls isSubclassOfClass:cls])) related=YES;
  if(related) {JBLog("wif install: %s related to hooked, skip",names[i]);continue;}
  if(!JBSignature(cls,@selector(layoutSubviews),"v",NULL) ||
     !JBSignature(cls,@selector(didMoveToWindow),"v",NULL)) {
   JBLog("wif install: %s rejected layout=%d window=%d",names[i],
     JBSignature(cls,@selector(layoutSubviews),"v",NULL),
     JBSignature(cls,@selector(didMoveToWindow),"v",NULL));
   continue;
  }
  /* bars getter 只查 method 存在性、不校验类型编码：旧类与 ST 类编码可能不同
   * （信号 ST 安装同款处理），trampoline 统一按 64 位 long long 接收，ABI 兼容。 */
  Method mActive=class_getInstanceMethod(cls,JBSel("numberOfActiveBars"));
  Method mBars=class_getInstanceMethod(cls,JBSel("numberOfBars"));
  if(!mActive || !mBars) {
   JBLog("wif install: %s rejected active=%d bars=%d",names[i],mActive!=NULL,mBars!=NULL);
   continue;
  }
  JBWifHooks[i].cls=cls;
  JBLog("wif install: hooked %s activeType=%s barsType=%s",names[i],
   mActive?method_getTypeEncoding(mActive):"-",
   mBars?method_getTypeEncoding(mBars):"-");
  JBSwap(cls,@selector(layoutSubviews),JBWifLayoutImp[i],&JBWifHooks[i].layout);
  JBSwap(cls,@selector(didMoveToWindow),JBWifWindowImp[i],&JBWifHooks[i].window);
  Method mSet=class_getInstanceMethod(cls,JBSel("setNumberOfActiveBars:"));
  if(mSet) JBSwap(cls,JBSel("setNumberOfActiveBars:"),JBWifActiveImp[i],&JBWifHooks[i].active);
  if(JBSignature(cls,@selector(traitCollectionDidChange:),"v","@"))
   JBSwap(cls,@selector(traitCollectionDidChange:),JBWifTraitsImp[i],&JBWifHooks[i].traits);
 }
}

/* ============================================================================
 * 1.0.42 iPhone Duo 三合一聚合图标接入
 *
 * 数据采集独立于各子功能 Enabled 开关（Duo 接管时用户可关闭电池/WiFi/信号/
 * 蜂窝各自的自定义皮肤），故在每个 Apply 的最早位置（callKey 提前 return 之前、
 * Enabled 判断之前）调用 JBDuoCollect*。采集只写 C 全局快照 JBDuoState，
 * 绘制 / 挂载 / 互斥隐藏 / 点击手势全部在 JBDuoManager（JBDuoBarView.m）。
 * ==========================================================================*/
/* 1.0.43 同号覆盖（真机反馈：必须先打开"电池图标"开关再开 Duo 才显示）：
 * Duo 是独立的三合一聚合模式，只由 DuoEnabled 控制。JBEnabled 是电池图标分组下
 * 的"启用图标"子开关（Root.plist item10，仅控制电池皮肤自定义），与 Duo 无关；
 * 旧逻辑 JBDuoEnabled&&JBEnabled 导致电池开关关闭时 Duo 不挂载。关闭时的彻底还原
 * 由 JBDuoApplyPrefs 按 JBDuoEnabled 走 setDuoEnabled:NO（teardown 幂等）。 */
static BOOL JBDuoActive(void) {
 return JBDuoEnabled;
}

/* 1.0.43#35：host 所属的 STUIStatusBar 数据容器（响应 currentData 的祖先）。
 * Duo 隐藏 glyph 已从 layer.hidden 改回 UIView.hidden，host 自身 hidden 会被
 * Duo 置 YES，不能再据此判断；Duo 只隐藏 glyph、不隐藏状态栏容器本身，故用
 * 容器的 window/hidden/alpha 判断该状态栏是否为当前活跃可见实例。 */
static UIView *JBDuoDataBarOf(UIView *h) {
 if(!h) return nil;
 UIView *v=h;
 for(int i=0; v && i<16; i++, v=v.superview) {
  if([v respondsToSelector:JBSel("currentData")]) return v;
 }
 return nil;
}
/* host 是否属于当前屏幕上活跃可见的状态栏。weak host 表累积主屏/锁屏/控制中心
 * 等多实例，只有活跃实例允许写全局快照，否则隐藏实例会把 wifiOn/netType 清零。
 * 找不到数据容器（旧 _UIStatusBar 体系）时回退到 host 自身可见性 + 类名判断。 */
static BOOL JBDuoHostLive(UIView *h) {
 if(!h || !h.window) return NO;
 UIView *bar=JBDuoDataBarOf(h);
 if(bar) {
  if(!bar.window) return NO;
  if(bar.hidden || bar.alpha < 0.05) return NO;
  return YES;
 }
 if(h.hidden || h.alpha < 0.05) return NO;
 if(!JBIsStatusBar(h)) return NO;
 return YES;
}
static void JBDuoCollectBattery(UIView *host) {
 if(!host || !host.window) return;
 if(![host respondsToSelector:JBSel("chargePercent")]) return;
 double level=((double(*)(id,SEL))objc_msgSend)(host,JBSel("chargePercent"));
 JBDuoState st=JBDuoStateGet();
 st.valid=1;
 st.batteryPct=JBIconPercent(level);
 st.charging=(JBIsCharging(host)!=0);
 JBDuoStateUpdate(&st);
}
static void JBDuoOnBatteryLayout(UIView *host) {
 if(!JBDuoActive() || !host || !host.window) return;
 JBDuoCollectBattery(host);
 /* 1.0.43 同号覆盖：只给活跃可见状态栏挂载，避免锁屏/控制中心等隐藏实例也建 bar
  * 造成重复图标；瞬时不可见（layout 早于 window 就绪）由每秒轮询用 live host 兜底。 */
 if(JBDuoHostLive(host)) [JBDuoManager.shared attachWithAnchor:host];
}
static void JBDuoCollectSignal(UIView *host) {
 if(!JBDuoActive() || !host || !host.window) return;
 /* 双卡容器（DualCellularSignal）内的信号视图统一由 JBDuoPollSignalDual 按主/副采集，
  * 避免两个 host 各自 Apply 时互相覆盖主卡 cellBars 造成格数闪烁。 */
 if(JBSigFindDualContainer(host)) return;
 if(![host respondsToSelector:JBSel("numberOfActiveBars")]) return;
 long long active=((long long(*)(id,SEL))objc_msgSend)(host,JBSel("numberOfActiveBars"));
 long long total=((long long(*)(id,SEL))objc_msgSend)(host,JBSel("numberOfBars"));
 if(total<=0) total=4;
 if(total>8) total=4;
 if(active<0) active=0;
 if(active>total) active=total;
 /* 原生格数映射到 Duo 底部 4 个圆点（按比例点亮）；双卡副卡由轮询 JBDuoPollSignalDual 补 */
 int bars=(int)llround((double)active*4.0/(double)total);
 if(bars<0) bars=0;
 if(bars>4) bars=4;
 JBDuoState st=JBDuoStateGet();
 st.valid=1;
 st.cellBars=bars;
 st.cellTotal=4;
 JBDuoStateUpdate(&st);
}
static void JBDuoCollectWifi(UIView *host) {
 if(!JBDuoActive() || !host || !host.window) return;
 /* 1.0.43 同号覆盖：只采用活跃可见 host。隐藏实例（多状态栏 / 系统关闭 WiFi）
  * 不在这里写空，统一由 JBDuoPollCollect 做"全隐藏才判关闭"，避免一个隐藏 host
  * 把主屏可见 host 刚写入的 wifiOn=1 覆盖成 0（真机 WiFi 始终不显示的根因）。 */
 if(!JBDuoHostLive(host)) return;
 long long active=0,total=3;
 if(!JBSigReadBars(host,&active,&total)) {
  /* live 但读不到格数（selector 不兼容 / 瞬时未布局）：保留 last-good，不清零 */
  static NSUInteger s_wifiNoBarsLogged=0;
  if(s_wifiNoBarsLogged<8) { s_wifiNoBarsLogged++; JBLog("duo wifi live but no bars selector cls=%s",object_getClassName(host)); }
  return;
 }
 if(total>3) total=3;
 if(active<0) active=0;
 if(active>total) active=total;
 JBDuoState st=JBDuoStateGet();
 st.valid=1;
 st.wifiOn=1;
 st.wifiBars=(int)active;
 JBDuoStateUpdate(&st);
}
static void JBDuoCollectCell(UIView *host) {
 if(!JBDuoActive() || !host || !host.window) return;
 /* 1.0.43 同号覆盖：只采用活跃可见 host。旧逻辑只查 window，锁屏/控制中心的
  * 网络类型 host 即使 hidden 也会进入并读空、把 netType 清空，导致主屏 5G 过一会
  * 消失；隐藏实例不覆盖，清空统一交给 JBDuoPollCollect 的"全隐藏"判定。 */
 if(!JBDuoHostLive(host)) return;
 NSString *raw=JBCellReadText(host);
 NSString *net=JBCellNormalize(raw);
 /* live 但读不到制式文字（瞬时未布局 / 读取方式不兼容）：保留 last-good，不清空 */
 if(!net || net.length==0) return;
 const char *utf=net.UTF8String;
 JBDuoState st=JBDuoStateGet();
 st.valid=1;
 memset(st.netType,0,sizeof(st.netType));
 if(utf) { strncpy(st.netType,utf,sizeof(st.netType)-1); st.netType[sizeof(st.netType)-1]=0; }
 JBDuoStateUpdate(&st);
}

/* 1.0.43 双卡轮询：Duo 底部 8 点。复用插件已验证的 DualCellularSignal 容器结构，
 * 递归收集其中有效信号视图（换算到 dual 坐标系、格数映射到 0..4），排序后取
 * 最前=主卡(数据卡)、最后=副卡。排序键：先按 y（上下排列时上=主），y 差<=3pt
 * 视为同一横排则按 x（左右排列时左=主）。容器内 >=2 个信号视图才判双卡
 * （cellBars2>0 触发 8 点），否则单卡保持 4 点。 */
static void JBDuoPollSignalDual(void) {
 if(!JBSigHosts || JBSigHosts.count==0) return;
 UIView *dual=nil;
 for(UIView *h in JBSigHosts.allObjects) {
  /* #35：Duo 用 UIView.hidden 隐藏 glyph，host 自身 hidden 是我们造成的，
   * 统一用 JBDuoHostLive 按所属状态栏容器的活跃性过滤，避免误跳过。 */
  if(!JBDuoHostLive(h)) continue;
  UIView *d=JBSigFindDualContainer(h);
  if(d){ dual=d; break; }
 }
 JBDuoState st=JBDuoStateGet();
 st.valid=1;
 if(!dual) {
  /* 无 DualCellularSignal 容器（单卡机 / 旧系统 / 非活跃状态栏）：保持单卡 4 点 */
  st.cellBars2=0;
  JBDuoStateUpdate(&st);
  return;
 }
 NSMutableArray *frames=[NSMutableArray array];
 NSMutableArray *vals=[NSMutableArray array];
 NSMutableArray *stack=[NSMutableArray arrayWithObject:dual];
 while(stack.count) {
  UIView *v=stack.lastObject;
  [stack removeLastObject];
  if(v!=dual) {
   long long a=0,t=4;
   if(JBSigReadBars(v,&a,&t)) {
    CGRect rf=[dual convertRect:v.bounds fromView:v];
    if(JBSigRectValid(rf) && rf.size.width>0.5 && rf.size.height>0.5) {
     int b=(int)llround((double)a*4.0/(double)t);
     if(b<0) b=0; if(b>4) b=4;
     [frames addObject:[NSValue valueWithCGRect:rf]];
     [vals addObject:@(b)];
    }
   }
  }
  for(UIView *sub in v.subviews) [stack addObject:sub];
 }
 NSUInteger n=frames.count;
 if(n>=2) {
  /* 选择排序：y 优先、同排 x 次之（无 block，纯 C 比较） */
  for(NSUInteger i=0;i<n;i++) {
   for(NSUInteger j=i+1;j<n;j++) {
    CGRect fi=[frames[i] CGRectValue];
    CGRect fj=[frames[j] CGRectValue];
    BOOL swap=NO;
    if(fj.origin.y < fi.origin.y - 3.0) swap=YES;
    else if(fabs(fj.origin.y-fi.origin.y)<=3.0 && fj.origin.x < fi.origin.x) swap=YES;
    if(swap) {
     [frames exchangeObjectAtIndex:i withObjectAtIndex:j];
     [vals exchangeObjectAtIndex:i withObjectAtIndex:j];
    }
   }
  }
  int mainBars=[vals[0] intValue];
  int subBars=[vals[n-1] intValue];
  st.cellBars=mainBars;
  st.cellBars2=subBars;
  st.cellTotal=4;
  JBDuoStateUpdate(&st);
  JBLog("duo poll dual sig=%lu main=%d sub=%d",(unsigned long)n,mainBars,subBars);
 } else {
  st.cellBars2=0;
  JBDuoStateUpdate(&st);
 }
}

/* ============================================================================
 * 1.0.43#35 STStatusBarData 权威采集（修复 WiFi 反相/抖动、双卡 8 点丢失）
 *
 * 旧方案遍历 weak host 表读 numberOfActiveBars / UILabel 文字，在 iOS17.3.1
 * ST 状态栏树上不可靠：Duo 用 UIView.hidden 隐藏 glyph 后 host.hidden 被污染、
 * 主卡不在 STUIStatusBarDualCellularSignalView 容器内（#30 真机日志）。
 * 竞品 DuoBar 已验证：读取 STUIStatusBar 的 currentData（或 currentAggregatedData），
 * 其 wifiEntry / cellularEntry / secondaryCellularEntry 是系统权威数据模型，
 * 不依赖任何视图显隐。
 *
 * 全部字段用 respondsToSelector + objc_msgSend 动态访问，iOS15–17 字段名若有
 * 差异也不会崩溃；secondaryCellularEntry 缺失时枚举 data 属性兜底找第二个
 * CellularEntry，并首次 dump 全部属性名到日志，便于真机核对真实字段。
 * ==========================================================================*/

/* 在一张 host 表里找其所属的、当前活跃可见的 STUIStatusBar 数据容器 */
static UIView *JBDuoScanTableForBar(NSHashTable *tab) {
 if(!tab) return nil;
 for(UIView *h in tab.allObjects) {
  if(![h isKindOfClass:UIView.class] || !h.window) continue;
  UIView *bar=JBDuoDataBarOf(h);
  if(!bar || !bar.window) continue;
  if(!bar.hidden && bar.alpha>=0.05) return bar;
 }
 return nil;
}
/* 依次从电池/WiFi/蜂窝/信号 host 表找活跃状态栏；找不到返回 nil（不采用锁屏/
 * 控制中心等隐藏实例，调用方据此走 host 兜底）。 */
static UIView *JBDuoFindActiveDataBar(void) {
 UIView *bar=JBDuoScanTableForBar(JBHosts);
 if(bar) return bar;
 bar=JBDuoScanTableForBar(JBWifHosts);
 if(bar) return bar;
 bar=JBDuoScanTableForBar(JBCellHosts);
 if(bar) return bar;
 return JBDuoScanTableForBar(JBSigHosts);
}
static id JBDuoDataEntry(id data,const char *name) {
 if(!data || !name) return nil;
 SEL sel=JBSel(name);
 if(![data respondsToSelector:sel]) return nil;
 return ((id(*)(id,SEL))objc_msgSend)(data,sel);
}
static BOOL JBDuoEntryEnabled(id e) {
 if(!e || ![e respondsToSelector:JBSel("isEnabled")]) return NO;
 return ((BOOL(*)(id,SEL))objc_msgSend)(e,JBSel("isEnabled"));
}
static long long JBDuoEntryInt(id e,const char *name) {
 if(!e || !name) return 0;
 SEL sel=JBSel(name);
 if(![e respondsToSelector:sel]) return 0;
 return ((long long(*)(id,SEL))objc_msgSend)(e,sel);
}

/* 首次拿到 data 时 dump 类名、全部属性名、主/副蜂窝 type，供真机核对字段 */
static int s_duoModelDumped=0;
static void JBDuoDumpDataModel(id data,UIView *bar,id cell,id cell2) {
 if(s_duoModelDumped) return;
 s_duoModelDumped=1;
 unsigned int pc=0;
 objc_property_t *props=class_copyPropertyList(object_getClass(data),&pc);
 NSMutableString *names=[NSMutableString string];
 for(unsigned i=0;i<pc;i++) {
  const char *pn=property_getName(props[i]);
  if(pn) [names appendFormat:JBStr("%s "),pn];
 }
 free(props);
 JBLog("duo model dump bar=%s data=%s props(%u): %s",
       object_getClassName(bar),object_getClassName(data),pc,names.UTF8String);
 if(cell) JBLog("duo model cellular enabled=%d value=%lld type=%lld",
                (int)JBDuoEntryEnabled(cell),JBDuoEntryInt(cell,"displayValue"),
                JBDuoEntryInt(cell,"type"));
 if(cell2) JBLog("duo model secondary enabled=%d value=%lld type=%lld",
                 (int)JBDuoEntryEnabled(cell2),JBDuoEntryInt(cell2,"displayValue"),
                 JBDuoEntryInt(cell2,"type"));
}

/* 在活跃状态栏子树内找网络制式文字（5G/4G/LTE）。优先 NetworkType 专用容器，
 * 找不到再对所有 UILabel 做严格 normalize（不匹配返回 nil，不会误采）。
 * 不依赖 JBCellHosts，故蜂窝皮肤开关关闭时 Duo 仍能读到制式。 */
static NSString *JBDuoFindNetTextInBar(UIView *bar) {
 if(!bar) return nil;
 NSMutableArray *stack=[NSMutableArray arrayWithObject:bar];
 int guard=0;
 NSString *fallback=nil;
 while(stack.count && guard<2000) {
  guard++;
  UIView *v=stack.lastObject;
  [stack removeLastObject];
  const char *cn=object_getClassName(v);
  if(cn && strstr(cn,"NetworkType")!=NULL) {
   NSString *net=JBCellNormalize(JBCellReadText(v));
   if(net.length) return net;
  }
  if([v isKindOfClass:UILabel.class]) {
   NSString *net=JBCellNormalize(((UILabel *)v).text);
   if(net.length && !fallback) fallback=net;
  }
  for(UIView *sub in v.subviews) [stack addObject:sub];
 }
 return fallback;
}

/* 1.0.43#37 自适应黑白：在活跃状态栏子树内读取系统前景色（时间/运营商文字的
 * textColor，电池/信号 glyph 的 bodyColor/foregroundColor/tintColor），判断当前
 * 背景深浅。复用 JBIconOutlineForRGB 的中性色判定（充电绿/蓝 tint 等彩色会被
 * 过滤，避免误判）。返回 Duo 语义：1=深底（Duo 用白），0=浅底（Duo 用黑），
 * -1=无法判断（调用方保留上次值）。stack 迭代、无 block；Duo 自身 UIImageView
 * 不响应 textColor/bodyColor 且 tintColor 为 nil，不会污染结果。 */
static int JBDuoDetectDark(UIView *bar) {
 if(!bar) return -1;
 NSMutableArray *stack=[NSMutableArray arrayWithObject:bar];
 int guard=0,bestChoice=-1,bestPri=-1;
 while(stack.count && guard<2000) {
  guard++;
  UIView *v=stack.lastObject;
  [stack removeLastObject];
  if(!v) continue;
  int choice=-1,pri=0;
  /* 优先级 3：可见文字视图 textColor（时间/运营商，随壁纸黑白，最可靠）。
   * 必须可见：被 Duo/系统隐藏的旧 label 颜色可能与当前前景不一致，跳过，
   * 避免遍历先命中隐藏 label 而误判；彩色文字会被 JBOutlineForUIColor 过滤。 */
  if(!v.hidden && v.alpha>=0.1 && [v respondsToSelector:@selector(textColor)]) {
   UIColor *tc=((UIColor*(*)(id,SEL))objc_msgSend)(v,@selector(textColor));
   int ch=JBOutlineForUIColor(tc,v.traitCollection);
   if(ch>=0){choice=ch;pri=3;}
  }
  /* 优先级 2：电池/信号 glyph 私有前景色 bodyColor/foregroundColor */
  if(choice<0) {
   for(NSString *name in @[JBStr("bodyColor"),JBStr("foregroundColor")]) {
    int ch=JBOutlineForUIColor(JBObjectGetter(v,name),v.traitCollection);
    if(ch>=0){choice=ch;pri=2;break;}
   }
  }
  /* 优先级 1：tintColor（仅中性黑白/灰会被接受，彩色被 JBIconOutlineForRGB 过滤） */
  if(choice<0) {
   int ch=JBOutlineForUIColor(v.tintColor,v.traitCollection);
   if(ch>=0){choice=ch;pri=1;}
  }
  if(choice>=0 && pri>bestPri){bestPri=pri;bestChoice=choice;}
  for(UIView *sub in v.subviews) [stack addObject:sub];
 }
 if(bestChoice<0) return -1;
 /* JBOutlineForUIColor：1=深色前景（浅底）→ Duo 黑 dark=0；0=浅色前景（深底）→ Duo 白 dark=1 */
 return bestChoice==0 ? 1 : 0;
}

/* 读 STStatusBarData 权威模型并写全局快照。成功返回 YES（调用方据此跳过不可靠的
 * host 合并）；无活跃 bar / 无 data 返回 NO，由调用方走 host 兜底。 */
static BOOL JBDuoCollectFromDataModel(void) {
 UIView *bar=JBDuoFindActiveDataBar();
 if(!bar) return NO;
 id data=nil;
 if([bar respondsToSelector:JBSel("currentData")])
  data=((id(*)(id,SEL))objc_msgSend)(bar,JBSel("currentData"));
 if(!data && [bar respondsToSelector:JBSel("currentAggregatedData")])
  data=((id(*)(id,SEL))objc_msgSend)(bar,JBSel("currentAggregatedData"));
 if(!data) return NO;

 JBDuoState st=JBDuoStateGet();
 st.valid=1;

 /* WiFi：wifiEntry.isEnabled 是权威开关（修复关 WiFi 反显、连 WiFi 不显示） */
 id w=JBDuoDataEntry(data,"wifiEntry");
 if(w) {
  long long dv=JBDuoEntryInt(w,"displayValue");
  if(dv<0) dv=0; if(dv>3) dv=3;
  st.wifiOn=JBDuoEntryEnabled(w)?1:0;
  st.wifiBars=(int)dv;
 }

 /* 1.0.43#38 飞行模式：airplaneModeEntry.isEnabled 权威；字段缺失时保持 0
  * （dump 日志列出全部属性，真机若没有该 entry 再补 item hook 兜底）。 */
 id air=JBDuoDataEntry(data,"airplaneModeEntry");
 if(air) st.airplane=JBDuoEntryEnabled(air)?1:0;

 /* 主卡蜂窝：cellularEntry.displayValue=信号格数，isEnabled=是否启用 */
 id cell=JBDuoDataEntry(data,"cellularEntry");
 if(cell) {
  long long dv=JBDuoEntryInt(cell,"displayValue");
  if(dv<0) dv=0; if(dv>4) dv=4;
  st.cellBars=JBDuoEntryEnabled(cell)?(int)dv:0;
  st.cellTotal=4;
 }

 /* 副卡：优先标准字段 secondaryCellularEntry；缺失则枚举 data 属性找第二个
  * 含 CellularEntry 的 entry（兼容不同 iOS 命名）。 */
 id cell2=JBDuoDataEntry(data,"secondaryCellularEntry");
 const char *secName="secondaryCellularEntry";
 if(!cell2) {
  unsigned int pc=0;
  objc_property_t *props=class_copyPropertyList(object_getClass(data),&pc);
  for(unsigned i=0;i<pc && !cell2;i++) {
   const char *pn=property_getName(props[i]);
   if(!pn || !strstr(pn,"CellularEntry")) continue;
   if(strcmp(pn,"cellularEntry")==0) continue;
   id cand=JBDuoDataEntry(data,pn);
   if(cand && [cand respondsToSelector:JBSel("isEnabled")]) {
    cell2=cand; secName=pn;
   }
  }
  free(props);
 }
 if(cell2) {
  long long dv2=JBDuoEntryInt(cell2,"displayValue");
  if(dv2<0) dv2=0; if(dv2>4) dv2=4;
  /* 副卡 entry 启用即判双卡（dualSim=1），即使副卡 0 格也画 8 点（右 4 点暗） */
  st.dualSim=JBDuoEntryEnabled(cell2)?1:0;
  st.cellBars2=st.dualSim?(int)dv2:0;
 } else {
  /* 单卡机 / 字段确实不存在：明确回到 4 点，避免残留上一次的 dualSim */
  st.dualSim=0;
  st.cellBars2=0;
 }

 /* 核心 entry（WiFi/主蜂窝）一个都读不到：视为该版本模型不可用，dump 后返回 NO，
  * 让调用方走 host 合并兜底，避免字段整体改名时 WiFi/双卡停更。 */
 if(!w && !cell) {
  JBDuoDumpDataModel(data,bar,cell,cell2);
  JBLog("duo model missing wifi/cellular entries, fallback hosts");
  return NO;
 }

 /* 制式文字：从活跃 bar 子树读取（不依赖 host 表），读到即更新，读不到保留
  * last-good；但 WiFi 关且主卡蜂窝禁用（飞行模式/无服务/关蜂窝）时权威清空，
  * 避免残留旧的 5G/4G。 */
 NSString *net=JBDuoFindNetTextInBar(bar);
 if(net.length>0) {
  const char *utf=net.UTF8String;
  memset(st.netType,0,sizeof(st.netType));
  if(utf) { strncpy(st.netType,utf,sizeof(st.netType)-1); st.netType[sizeof(st.netType)-1]=0; }
 } else if(!st.wifiOn && cell && !JBDuoEntryEnabled(cell)) {
  memset(st.netType,0,sizeof(st.netType));
 }

 JBDuoStateUpdate(&st);
 JBDuoDumpDataModel(data,bar,cell,cell2);
 JBLog("duo model ok bar=%s wifi=%d/%d cell=%d/%d sec=%d/%d net='%s' secField=%s air=%d",
       object_getClassName(bar),st.wifiOn,st.wifiBars,st.cellBars,st.cellTotal,
       st.cellBars2,st.dualSim,st.netType,secName,(int)st.airplane);
 return YES;
}

/* 1.0.43#35 每秒轮询采集（由 JBDuoManager 定时器在启用时调用，声明见 JBDuoBarView.h）。
 * 主路径：STStatusBarData 权威模型（WiFi/主卡/副卡/制式）；模型不可用时回退到
 * 各 host 表合并（旧逻辑，读空保留 last-good，仅"无可见 host 且存在系统隐藏
 * host"才判 WiFi 关闭/制式消失）。电池始终走 host（chargePercent 模型稳定）。 */
void JBDuoPollCollect(void) {
 @try {
 BOOL wLive=NO,wHidden=NO,wGot=NO;
 BOOL cLive=NO,cHidden=NO,cGot=NO;
 JBDuoState now;
 static int s_lastWifi=-1,s_lastBars=-1,s_lastDual=-1,s_lastDualSim=-1;
 static int s_lastDark=-1;
 static char s_lastNet[16]={0};
 if(!JBDuoActive()) return;

 /* 电池：第一个活跃状态栏且响应 chargePercent 的 host 采集，并兜底挂载 Duo
  * （不再只依赖电池 hook 的 layout 回调——电池子开关关闭 / hook 未触发时，
  * 每秒轮询也能把 bar 挂到当前状态栏容器）。JBDuoHostLive 已按所属 STUIStatusBar
  * 容器活跃性判断，Duo 用 UIView.hidden 隐藏 glyph 不会污染该判断。 */
 if(JBHosts) {
  for(UIView *h in JBHosts.allObjects) {
   if(!JBDuoHostLive(h)) continue;
   if(![h respondsToSelector:JBSel("chargePercent")]) continue;
   JBDuoCollectBattery(h);
   [JBDuoManager.shared attachWithAnchor:h];
   break;
  }
 }

 /* 权威数据模型：成功则跳过不可靠的 host 合并，避免隐藏实例 / 自己隐藏自己
  * 导致的 WiFi 反相、5G/WiFi 抖动、双卡 8 点丢失。 */
 BOOL modelOK=JBDuoCollectFromDataModel();

 /* 1.0.43#37 自适应黑白：无论数据模型成功与否，都从活跃状态栏子树读系统前景
  * 深浅并写回全局 dark（绘制层按 DuoAdaptiveColor 决定是否采用）。仅在结果变化
  * 时更新快照并打一条日志；bar tick 的 memcmp 检测到 dark 变化即自动重绘。 */
 {
  UIView *darkBar=JBDuoFindActiveDataBar();
  int dc=JBDuoDetectDark(darkBar);
  if(dc>=0 && dc!=s_lastDark) {
   JBDuoState ds=JBDuoStateGet();
   if(ds.dark!=dc) { ds.dark=dc; JBDuoStateUpdate(&ds); }
   JBLog("duo dark=%d bar=%s",dc,darkBar?object_getClassName(darkBar):"(nil)");
   s_lastDark=dc;
  }
 }

 if(!modelOK) {
  /* ---- 兜底：data model 不可用（旧系统 / 字段缺失 / 无活跃 bar）时走 host ---- */

  /* WiFi 合并：可见 host 读到 bars 即采用；若没有任何可见 host、但表里存在被系统
   * 隐藏的 WiFi host（WiFi 关闭 / 无网络，视图仍在树中但 hidden），才判关闭；
   * 表空（尚未采集到）时保留 last-good，避免误清。 */
  if(JBWifHosts) {
   for(UIView *h in JBWifHosts.allObjects) {
    if(![h isKindOfClass:UIView.class]) continue;
    if(JBDuoHostLive(h)) {
     wLive=YES;
     long long active=0,total=3;
     if(JBSigReadBars(h,&active,&total)) {
      if(total>3) total=3;
      if(active<0) active=0;
      if(active>total) active=total;
      JBDuoState st=JBDuoStateGet();
      st.valid=1; st.wifiOn=1; st.wifiBars=(int)active;
      JBDuoStateUpdate(&st);
      wGot=YES;
      break;
     }
    } else if(h.window && (h.hidden || h.alpha<0.05)) {
     wHidden=YES;
    }
   }
  }
  if(!wGot && !wLive && wHidden) {
   JBDuoState st=JBDuoStateGet();
   if(st.wifiOn!=0 || st.wifiBars!=0) {
    st.wifiOn=0; st.wifiBars=0; JBDuoStateUpdate(&st);
    JBLog("duo poll wifi off (no live host, hidden present)");
   }
  }

  /* 制式合并：可见 host 读到非空文字即采用；可见但读空保留 last-good；一个可见
   * host 都没有、但存在隐藏的制式 host（无服务 / 飞行模式）才清空。 */
  if(JBCellHosts) {
   for(UIView *h in JBCellHosts.allObjects) {
    if(![h isKindOfClass:UIView.class]) continue;
    if(JBDuoHostLive(h)) {
     cLive=YES;
     NSString *raw=JBCellReadText(h);
     NSString *net=JBCellNormalize(raw);
     if(net && net.length>0) {
      const char *utf=net.UTF8String;
      JBDuoState st=JBDuoStateGet();
      st.valid=1;
      memset(st.netType,0,sizeof(st.netType));
      if(utf){ strncpy(st.netType,utf,sizeof(st.netType)-1); st.netType[sizeof(st.netType)-1]=0; }
      JBDuoStateUpdate(&st);
      cGot=YES;
      break;
     }
    } else if(h.window && (h.hidden || h.alpha<0.05)) {
     cHidden=YES;
    }
   }
  }
  if(!cGot && !cLive && cHidden) {
   JBDuoState st=JBDuoStateGet();
   if(st.netType[0]!=0) {
    memset(st.netType,0,sizeof(st.netType)); JBDuoStateUpdate(&st);
    JBLog("duo poll net clear (no live host, hidden present)");
   }
  }

  /* 双卡信号（内部已做可见性过滤） */
  JBDuoPollSignalDual();
 }

 /* 状态变化时打一条精简日志（静态上次值，避免每秒刷盘），供真机定位采集来源 */
 now=JBDuoStateGet();
 if(now.wifiOn!=s_lastWifi || now.wifiBars!=s_lastBars ||
    now.cellBars2!=s_lastDual || now.dualSim!=s_lastDualSim ||
    strncmp(now.netType,s_lastNet,sizeof(s_lastNet))!=0) {
  JBLog("duo poll state model=%d wifi=%d/%d net='%s' cell=%d dual=%d dualSim=%d (wN=%lu wLive=%d wHidden=%d cN=%lu cLive=%d cHidden=%d bN=%lu)",
        (int)modelOK,now.wifiOn,now.wifiBars,now.netType,now.cellBars,now.cellBars2,now.dualSim,
        JBWifHosts?(unsigned long)JBWifHosts.count:0,(int)wLive,(int)wHidden,
        JBCellHosts?(unsigned long)JBCellHosts.count:0,(int)cLive,(int)cHidden,
        JBHosts?(unsigned long)JBHosts.count:0);
  s_lastWifi=now.wifiOn; s_lastBars=now.wifiBars; s_lastDual=now.cellBars2;
  s_lastDualSim=now.dualSim;
  memset(s_lastNet,0,sizeof(s_lastNet));
  strncpy(s_lastNet,now.netType,sizeof(s_lastNet)-1);
 }
 } @catch(NSException *e) {
  JBLog("duo poll exception: %s", e.name.UTF8String ?: "?");
 }
}

/* JBReload 读偏好后调用：填充 JBDuoPrefs 下发管理器，并立即对已存在的电池
 * host 挂载一次（开启 Duo 时不必等下一次状态栏 layout）。 */
static void JBDuoApplyPrefs(void) {
 JBDuoPrefs pf;
 memset(&pf,0,sizeof(pf));
 pf.scale=JBDuoScale;
 pf.offX=JBDuoOffX; pf.offY=JBDuoOffY;
 pf.centerX=JBDuoCenterX; pf.centerY=JBDuoCenterY;
 pf.numPos=JBDuoNumPos;
 pf.fontScale=JBDuoFontScale;
 pf.bolt=JBDuoBolt?1:0;
 pf.stateColor=JBDuoStateColor?1:0;
 pf.netType=JBDuoNetType?1:0;
 pf.adaptive=JBDuoAdaptiveColor?1:0;
 /* 颜色三段（自适应/白/黑）+ 飞行模式 */
 pf.colorMode=JBDuoColorMode;
 pf.airplane=JBDuoAirplane?1:0;
 BOOL active=JBDuoActive();
 [JBDuoManager.shared applyPrefs:&pf];
 [JBDuoManager.shared setDuoEnabled:active];
 if(active) {
  for(UIView *h in JBHosts.allObjects) JBDuoOnBatteryLayout(h);
  /* 立即轮询一次，避免等 1 秒定时器才拿到 WiFi/制式/双卡 */
  JBDuoPollCollect();
  /* 1.0.44#41：poll 可能刚更新 dark/状态快照，用最新快照对所有已挂载 bar 再刷一次，
   * 保证设置页切「自适应/白/黑」后圆环立即变色，不等下一秒 tick。 */
  [JBDuoManager.shared refreshAllBars];
 }
 JBLog("reload duo active=%d duo=%d master=%d scale=%.2f off=%.1f,%.1f center=%.1f,%.1f num=%d font=%.2f bolt=%d color=%d net=%d adapt=%d mode=%d air=%d",
  (int)active,(int)JBDuoEnabled,(int)JBEnabled,JBDuoScale,JBDuoOffX,JBDuoOffY,JBDuoCenterX,JBDuoCenterY,
  JBDuoNumPos,JBDuoFontScale,(int)JBDuoBolt,(int)JBDuoStateColor,(int)JBDuoNetType,(int)JBDuoAdaptiveColor,
  JBDuoColorMode,(int)JBDuoAirplane);
}

static void JBInstall(void) {
 const char *names[]={"_UIBatteryView","STUIBatteryView"};
 for(unsigned i=0;i<2;i++) {
  if(JBHooks[i].cls) continue;
  Class cls=objc_getClass(names[i]);
  if(!cls || ![cls isSubclassOfClass:UIView.class]) {JBLog("install: candidate %s missing",names[i]);continue;}
  BOOL related=NO;
  for(unsigned j=0;j<2;j++) if(JBHooks[j].cls && ([cls isSubclassOfClass:JBHooks[j].cls] || [JBHooks[j].cls isSubclassOfClass:cls])) related=YES;
  if(related) continue;
  if(!JBSignature(cls,@selector(layoutSubviews),"v",NULL) || !JBSignature(cls,@selector(didMoveToWindow),"v",NULL)
     || !JBSignature(cls,JBSel("setChargePercent:"),"v","d")
     || !JBSignature(cls,JBSel("chargePercent"),"d",NULL)) {
   JBLog("install: %s rejected layout=%d window=%d set=%d get=%d",names[i],
     JBSignature(cls,@selector(layoutSubviews),"v",NULL),JBSignature(cls,@selector(didMoveToWindow),"v",NULL),
     JBSignature(cls,JBSel("setChargePercent:"),"v","d"),
     JBSignature(cls,JBSel("chargePercent"),"d",NULL));
   continue;
  }
  JBHooks[i].cls=cls;
  JBLog("install: hooked %s",names[i]);
  JBSwap(cls,@selector(layoutSubviews),i?(IMP)JBLayout1:(IMP)JBLayout0,&JBHooks[i].layout);
  JBSwap(cls,JBSel("setChargePercent:"),i?(IMP)JBCharge1:(IMP)JBCharge0,&JBHooks[i].charge);
  JBSwap(cls,@selector(didMoveToWindow),i?(IMP)JBWindow1:(IMP)JBWindow0,&JBHooks[i].window);
  if(JBSignature(cls,@selector(tintColorDidChange),"v",NULL))
   JBSwap(cls,@selector(tintColorDidChange),i?(IMP)JBTint1:(IMP)JBTint0,&JBHooks[i].tint);
  if(JBSignature(cls,@selector(traitCollectionDidChange:),"v","@"))
   JBSwap(cls,@selector(traitCollectionDidChange:),i?(IMP)JBTraits1:(IMP)JBTraits0,&JBHooks[i].traits);
 }
 JBSigInstall();
 JBCellInstall();
 JBWifInstall();
}
static BOOL JBBoolPref(const char *key,BOOL fallback) {
 CFPropertyListRef value=CFPreferencesCopyAppValue(JBCFStr(key),JBDomain);
 BOOL result=fallback;
 if(value) {
  if(CFGetTypeID(value)==CFBooleanGetTypeID()) result=CFBooleanGetValue(value);
  else if(CFGetTypeID(value)==CFNumberGetTypeID()) {long n=0; if(CFNumberGetValue((CFNumberRef)value,kCFNumberLongType,&n)) result=(n!=0);}
  CFRelease(value);
 }
 return result;
}
static double JBDoublePref(const char *key,double fallback) {
 CFPropertyListRef value=CFPreferencesCopyAppValue(JBCFStr(key),JBDomain);
 double result=fallback;
 if(value) {
  if(CFGetTypeID(value)==CFStringGetTypeID()) {
   char buffer[40];
   if(CFStringGetCString((CFStringRef)value,buffer,sizeof buffer,kCFStringEncodingUTF8)) {
    char *end=NULL;double parsed=strtod(buffer,&end);
    if(end&&*end=='\0'&&isfinite(parsed)) result=parsed;
   }
  } else if(CFGetTypeID(value)==CFNumberGetTypeID()) {
   double parsed=0;
   if(CFNumberGetValue((CFNumberRef)value,kCFNumberDoubleType,&parsed)&&isfinite(parsed)) result=parsed;
  }
  CFRelease(value);
 }
 return result;
}
static int JBIntPref(const char *key,int fallback) {
 CFPropertyListRef value=CFPreferencesCopyAppValue(JBCFStr(key),JBDomain);
 int result=fallback;
 if(value) {
  if(CFGetTypeID(value)==CFNumberGetTypeID()) {
   long parsed=0;
   if(CFNumberGetValue((CFNumberRef)value,kCFNumberLongType,&parsed)) result=(int)parsed;
  } else if(CFGetTypeID(value)==CFStringGetTypeID()) {
   char buffer[40];
   if(CFStringGetCString((CFStringRef)value,buffer,sizeof buffer,kCFStringEncodingUTF8)) {
    char *end=NULL;long parsed=strtol(buffer,&end,10);
    if(end&&*end=='\0') result=(int)parsed;
   }
  } else if(CFGetTypeID(value)==CFBooleanGetTypeID()) {
   result=CFBooleanGetValue((CFBooleanRef)value)?1:0;
  }
  CFRelease(value);
 }
 return result;
}
/* 1.0.41：判断某个偏好键是否真实存在于偏好域（区别于读到 fallback 默认值）。
 * 用于 respring 后区分"设置页根本没写进盘"与"写了但 SB 读取/应用异常"。 */
static BOOL JBKeyPresent(const char *key) {
 CFPropertyListRef value=CFPreferencesCopyAppValue(JBCFStr(key),JBDomain);
 if(value){CFRelease(value);return YES;}
 return NO;
}
static void JBReload(void) {
 JBKeysInit();JBDomainInit();
 /* 1.0.44：每次收到 changed 通知重载前，强制从 cfprefsd/磁盘同步本域。
  * 否则 SB 进程内 CFPreferences 可能返回旧缓存（设置页颜色段/步进器刚写入的
  * DuoColorMode/DuoScale 读不到，表现为颜色不变、尺寸停在旧值）。
  * 与 Prefs 侧 JBBridgeSync 同一跨进程缓存问题。 */
 if(JBDomain) CFPreferencesAppSynchronize(JBDomain);
 CFPropertyListRef value=CFPreferencesCopyAppValue(JBCFStr("Enabled"),JBDomain);
 JBEnabled=YES;
 if(value) {if(CFGetTypeID(value)==CFBooleanGetTypeID()) JBEnabled=CFBooleanGetValue(value); CFRelease(value);}
 JBShowDigits=JBBoolPref("DigitsEnabled",YES);
 JBFontSystem=JBBoolPref("SystemFont",NO);
 JBChargeAnim=JBBoolPref("ChargeAnim",YES);
 JBSpeed=JBDoublePref("AnimSpeed",1.0);
 if(JBSpeed<0.2) JBSpeed=0.2;
 if(JBSpeed>5.0) JBSpeed=5.0;
 JBFontCap=JBDoublePref("FontCap",8.9);
 if(JBFontCap<7.5) JBFontCap=7.5;
 if(JBFontCap>9.5) JBFontCap=9.5;
 JBShape=JBIntPref("IconShape",0);
 if(JBShape<0) JBShape=0;
 if(JBShape>JB_SHAPE_MAX) JBShape=JB_SHAPE_MAX;
 JBTheme=JBIntPref("Theme",0);
 if(JBTheme<0) JBTheme=0;
 if(JBTheme>8) JBTheme=8;
 JBWaterFill=JBBoolPref("WaterFill",NO);
 JBGlossOn=JBBoolPref("GlossOn",YES);
 JBSpinWhen=JBIntPref("SpinWhen",1);
 if(JBSpinWhen<0) JBSpinWhen=0;
 if(JBSpinWhen>4) JBSpinWhen=4;
 JBSpinSeconds=JBDoublePref("SpinSeconds",3.0);
 if(JBSpinSeconds<0.8) JBSpinSeconds=0.8;
 if(JBSpinSeconds>8.0) JBSpinSeconds=8.0;
 JBSpinAxis=JBIntPref("SpinAxis",0);
 if(JBSpinAxis<0) JBSpinAxis=0;
 if(JBSpinAxis>1) JBSpinAxis=1;
 JBStroke=JBIntPref("StrokeWeight",1);
 if(JBStroke<0) JBStroke=0;
 if(JBStroke>2) JBStroke=2;
 JBLowColor=JBBoolPref("LowBatteryColor",YES);
 JBChargeBreath=JBBoolPref("ChargeBreath",YES);
 JBDigitStroke=JBBoolPref("DigitStroke",YES);
 JBFullGlow=JBBoolPref("FullGlow",YES);
 JBPercentDX=JBDoublePref("OffsetX",0.0);
 JBPercentDY=JBDoublePref("OffsetY",4.3);
 if(JBPercentDX<-40.0) JBPercentDX=-40.0;
 if(JBPercentDX>40.0) JBPercentDX=40.0;
 if(JBPercentDY<-40.0) JBPercentDY=-40.0;
 if(JBPercentDY>40.0) JBPercentDY=40.0;
 JBBatteryScale=JBDoublePref("BatteryScale",1.0);
 if(!(JBBatteryScale>0.0)||!isfinite(JBBatteryScale)) JBBatteryScale=1.0;
 if(JBBatteryScale<0.5) JBBatteryScale=0.5;
 if(JBBatteryScale>1.3) JBBatteryScale=1.3;
 JBBatOffX=JBDoublePref("BatteryOffsetX",0.0);
 JBBatOffY=JBDoublePref("BatteryOffsetY",0.0);
 if(JBBatOffX<-20.0) JBBatOffX=-20.0;
 if(JBBatOffX>20.0) JBBatOffX=20.0;
 if(JBBatOffY<-20.0) JBBatOffY=-20.0;
 if(JBBatOffY>20.0) JBBatOffY=20.0;
 JBLog("reload battery scale=%.2f off=%.1f,%.1f",JBBatteryScale,JBBatOffX,JBBatOffY);
 JBLog("reload battery-pos scale=%.2f[%d] offX=%.1f[%d] offY=%.1f[%d] dx=%.2f[%d] dy=%.2f[%d] font=%.2f[%d]",
  JBBatteryScale,JBKeyPresent("BatteryScale"),JBBatOffX,JBKeyPresent("BatteryOffsetX"),
  JBBatOffY,JBKeyPresent("BatteryOffsetY"),JBPercentDX,JBKeyPresent("OffsetX"),
  JBPercentDY,JBKeyPresent("OffsetY"),JBFontCap,JBKeyPresent("FontCap"));
 JBSigEnabled=JBBoolPref("SignalEnabled",NO);
 JBSigShape=JBSignalNormalizeStyle(JBIntPref("SignalShape",0));
 if(JBSigShape<0) JBSigShape=0;
 if(JBSigShape>=JB_SIGNAL_STYLE_COUNT) JBSigShape=JB_SIGNAL_STYLE_COUNT-1;
 JBSigScale=JBDoublePref("SignalScale",1.0);
 if(!(JBSigScale>0.0)||!isfinite(JBSigScale)) JBSigScale=1.0;
 if(JBSigScale<0.5) JBSigScale=0.5;
 if(JBSigScale>1.3) JBSigScale=1.3;
 JBSigOffX=JBDoublePref("SignalOffsetX",0.0);
 JBSigOffY=JBDoublePref("SignalOffsetY",0.0);
 if(JBSigOffX<-20.0) JBSigOffX=-20.0;
 if(JBSigOffX>20.0) JBSigOffX=20.0;
 if(JBSigOffY<-20.0) JBSigOffY=-20.0;
 if(JBSigOffY>20.0) JBSigOffY=20.0;
 /* 1.0.36：设置页「单卡/双卡」手动切换器已下线，统一按真机实际卡数自动适配（-1）；
  * 忽略历史残留 SignalMode（旧版可能落盘 0/1）：双卡机走容器 combo、单卡机走单卡条。 */
 JBSigMode=-1;
 JBLog("reload signal enabled=%d shape=%d scale=%.2f mode=%d",
       (int)JBSigEnabled,JBSigShape,JBSigScale,JBSigMode);
 JBCellEnabled=JBBoolPref("CellularEnabled",NO);
 JBCellShape=JBIntPref("CellularShape",0);
 if(JBCellShape<0) JBCellShape=0;
 if(JBCellShape>=JB_CELLULAR_STYLE_COUNT) JBCellShape=JB_CELLULAR_STYLE_COUNT-1;
 JBCellScale=JBDoublePref("CellularScale",1.0);
 if(!(JBCellScale>0.0)||!isfinite(JBCellScale)) JBCellScale=1.0;
 if(JBCellScale<0.5) JBCellScale=0.5;
 if(JBCellScale>1.3) JBCellScale=1.3;
 JBCellOffX=JBDoublePref("CellularOffsetX",0.0);
 JBCellOffY=JBDoublePref("CellularOffsetY",0.0);
 if(JBCellOffX<-20.0) JBCellOffX=-20.0;
 if(JBCellOffX>20.0) JBCellOffX=20.0;
 if(JBCellOffY<-20.0) JBCellOffY=-20.0;
 if(JBCellOffY>20.0) JBCellOffY=20.0;
 JBLog("reload cellular enabled=%d shape=%d scale=%.2f",
       (int)JBCellEnabled,JBCellShape,JBCellScale);
 JBWifEnabled=JBBoolPref("WifiEnabled",NO);
 JBWifShape=JBIntPref("WifiShape",0);
 if(JBWifShape<0) JBWifShape=0;
 if(JBWifShape>=JB_WIFI_STYLE_COUNT) JBWifShape=JB_WIFI_STYLE_COUNT-1;
 JBWifScale=JBDoublePref("WifiScale",1.0);
 if(!(JBWifScale>0.0)||!isfinite(JBWifScale)) JBWifScale=1.0;
 if(JBWifScale<0.5) JBWifScale=0.5;
 if(JBWifScale>1.3) JBWifScale=1.3;
 JBWifOffX=JBDoublePref("WifiOffsetX",0.0);
 JBWifOffY=JBDoublePref("WifiOffsetY",0.0);
 if(JBWifOffX<-20.0) JBWifOffX=-20.0;
 if(JBWifOffX>20.0) JBWifOffX=20.0;
 if(JBWifOffY<-20.0) JBWifOffY=-20.0;
 if(JBWifOffY>20.0) JBWifOffY=20.0;
 JBLog("reload wifi enabled=%d shape=%d scale=%.2f",
       (int)JBWifEnabled,JBWifShape,JBWifScale);
 /* 1.0.42 iPhone Duo 三合一：偏好读取 + 下发管理器（默认关闭，保持原装） */
 JBDuoEnabled=JBBoolPref("DuoEnabled",NO);
 JBDuoScale=JBDoublePref("DuoScale",1.0);
 if(!(JBDuoScale>0.0)||!isfinite(JBDuoScale)) JBDuoScale=1.0;
 if(JBDuoScale<0.5) JBDuoScale=0.5;
 if(JBDuoScale>1.5) JBDuoScale=1.5;
 JBDuoOffX=JBDoublePref("DuoOffsetX",0.0);
 JBDuoOffY=JBDoublePref("DuoOffsetY",0.0);
 if(JBDuoOffX<-30.0) JBDuoOffX=-30.0; if(JBDuoOffX>30.0) JBDuoOffX=30.0;
 if(JBDuoOffY<-30.0) JBDuoOffY=-30.0; if(JBDuoOffY>30.0) JBDuoOffY=30.0;
 JBDuoCenterX=JBDoublePref("DuoCenterX",0.0);
 JBDuoCenterY=JBDoublePref("DuoCenterY",0.0);
 if(JBDuoCenterX<-15.0) JBDuoCenterX=-15.0; if(JBDuoCenterX>15.0) JBDuoCenterX=15.0;
 if(JBDuoCenterY<-15.0) JBDuoCenterY=-15.0; if(JBDuoCenterY>15.0) JBDuoCenterY=15.0;
 JBDuoNumPos=JBIntPref("DuoNumPos",0);
 if(JBDuoNumPos<0) JBDuoNumPos=0; if(JBDuoNumPos>2) JBDuoNumPos=2;
 JBDuoFontScale=JBDoublePref("DuoFontScale",1.0);
 if(!(JBDuoFontScale>0.0)||!isfinite(JBDuoFontScale)) JBDuoFontScale=1.0;
 if(JBDuoFontScale<0.7) JBDuoFontScale=0.7; if(JBDuoFontScale>1.5) JBDuoFontScale=1.5;
 JBDuoBolt=JBBoolPref("DuoBolt",NO);
 JBDuoStateColor=JBBoolPref("DuoStateColor",NO);
 JBDuoNetType=JBBoolPref("DuoNetType",NO);
 JBDuoAdaptiveColor=JBBoolPref("DuoAdaptiveColor",YES);
 /* 颜色三段（自适应 0 / 白 1 / 黑 2）：DuoColorMode 存在则用它；否则从旧
  * DuoAdaptiveColor 迁移（旧开关开=自适应 0；关=固定黑 2）。旧版「自定义」值 3
  * 已下线，统一归并到 0 自适应，避免读到悬空模式。 */
 int cm=JBIntPref("DuoColorMode",-1);
 if(cm<0) cm=JBDuoAdaptiveColor?0:2;
 if(cm<0) cm=0; if(cm>2) cm=0;
 JBDuoColorMode=cm;
 JBDuoAirplane=JBBoolPref("DuoAirplane",YES);
 JBDuoApplyPrefs();
 JBLog("reload enabled=%d digits=%d sysfont=%d anim=%d speed=%.2f dx=%.2f dy=%.2f shape=%d theme=%d stroke=%d waterfill=%d gloss=%d spinwhen=%d spinsec=%.2f spinaxis=%d low=%d breath=%d digitstroke=%d glow=%d",JBEnabled,JBShowDigits,JBFontSystem,JBChargeAnim,JBSpeed,JBPercentDX,JBPercentDY,JBShape,JBTheme,JBStroke,(int)JBWaterFill,(int)JBGlossOn,JBSpinWhen,JBSpinSeconds,JBSpinAxis,(int)JBLowColor,(int)JBChargeBreath,(int)JBDigitStroke,(int)JBFullGlow);
 for(UIView *host in JBHosts.allObjects) {JBApply(host);[host setNeedsLayout];}
 if(JBSigHosts) {
  JBLog("reload signal hosts=%lu",(unsigned long)JBSigHosts.count);
  for(UIView *host in JBSigHosts.allObjects) {JBSigApply(host);[host setNeedsLayout];}
 }
 if(JBCellHosts) {
  JBLog("reload cellular hosts=%lu",(unsigned long)JBCellHosts.count);
  for(UIView *host in JBCellHosts.allObjects) {JBCellApply(host);[host setNeedsLayout];}
 }
 if(JBWifHosts) {
  JBLog("reload wifi hosts=%lu",(unsigned long)JBWifHosts.count);
  for(UIView *host in JBWifHosts.allObjects) {JBWifApply(host);[host setNeedsLayout];}
 }
}

/* ---- 0.3.0 settings bridge ------------------------------------------------
   Preferences crashed inside CoreFoundation the moment it touched a string
   object coming from our dylib (JBSGroupAction -> URLWithString: ->
   CFStringGetLength), with a PAC-style SIGBUS. So the preferences side now
   only posts a plain C-level Darwin notification; every piece of UIKit work
   happens here, in SpringBoard, where the same dylib is already proven to run
   (the status bar hook applies and draws). --------------------------------- */

static UIImage *JBCardImage(void) {
 Dl_info location={0};
 if(!dladdr((const void *)&JBCardImage,&location) || !location.dli_fname) return nil;
 const char *slash=strrchr(location.dli_fname,'/');
 if(!slash) return nil;
 static const char suffix[]="/JiboBatteryIconResources.bundle/SponsorWeChat.jpeg";
 size_t directoryLength=(size_t)(slash-location.dli_fname);
 if(directoryLength+sizeof(suffix)>PATH_MAX) return nil;
 char path[PATH_MAX];
 int written=snprintf(path,sizeof(path),"%.*s%s",(int)directoryLength,location.dli_fname,suffix);
 if(written<=0 || (size_t)written>=sizeof(path)) return nil;
 UIImage *image=[UIImage imageWithContentsOfFile:[NSString stringWithUTF8String:path]];
 if(!image || image.size.width<=0 || image.size.height<=0) return nil;
 return image;
}

static void JBShowSponsorCard(void) {
 @try {
  UIImage *image=JBCardImage();
  if(!image) {JBLog("bridge sponsor: image missing");return;}
  UIViewController *host=nil;
  for(UIWindow *window in UIApplication.sharedApplication.windows)
   if(window.isKeyWindow && window.rootViewController) {host=window.rootViewController;break;}
  if(!host) {
   for(UIWindow *window in UIApplication.sharedApplication.windows)
    if(window.rootViewController) {host=window.rootViewController;break;}
  }
  if(!host) {JBLog("bridge sponsor: no host controller");return;}
  while(host.presentedViewController) host=host.presentedViewController;
  UIViewController *page=[UIViewController new];
  UIView *root=page.view;
  root.backgroundColor=[UIColor colorWithWhite:0.0 alpha:0.92];
  CGFloat width=root.bounds.size.width,height=root.bounds.size.height;
  if(width<=0 || height<=0) {width=[UIScreen mainScreen].bounds.size.width;height=[UIScreen mainScreen].bounds.size.height;}
  CGFloat ratio=image.size.height/image.size.width;
  CGFloat drawWidth=width*0.80,drawHeight=drawWidth*ratio;
  if(drawHeight>height*0.62) {drawHeight=height*0.62;drawWidth=drawHeight/ratio;}
  UIImageView *picture=[[UIImageView alloc] initWithImage:image];
  picture.frame=CGRectMake((width-drawWidth)/2,(height-drawHeight)/2-30,drawWidth,drawHeight);
  picture.contentMode=UIViewContentModeScaleAspectFit;
  picture.accessibilityLabel=JBStr("微信支付赞助二维码");
  UILabel *hint=[[UILabel alloc] initWithFrame:CGRectMake(0,CGRectGetMaxY(picture.frame)+18,width,44)];
  hint.text=JBStr("微信扫码赞助，完全自愿");
  hint.textColor=UIColor.whiteColor;
  hint.textAlignment=NSTextAlignmentCenter;
  hint.font=[UIFont systemFontOfSize:16];
  UIButton *close=[UIButton buttonWithType:UIButtonTypeSystem];
  close.frame=CGRectMake(width/2-80,height-110,160,52);
  [close setTitle:JBStr("关闭") forState:UIControlStateNormal];
  close.titleLabel.font=[UIFont boldSystemFontOfSize:19];
  close.backgroundColor=[UIColor colorWithWhite:1.0 alpha:0.14];
  close.layer.cornerRadius=12.0;
  [close setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
  [close addTarget:JBTapTargetObject() action:JBSel("jb014ClosePage:") forControlEvents:UIControlEventTouchUpInside];
  [root addSubview:picture];
  [root addSubview:hint];
  [root addSubview:close];
  [host presentViewController:page animated:YES completion:nil];
  JBLog("bridge sponsor: sheet shown %.0fx%.0f image=%.0fx%.0f",width,height,drawWidth,drawHeight);
 } @catch(NSException *exception) {
  JBLog("bridge sponsor threw %s: %s",exception.name.UTF8String,exception.reason.UTF8String);
 }
}

static void JBOpenQQFromBridge(void) {
 @try {
  NSURL *url=[NSURL URLWithString:JBStr("mqqapi://card/show_pslcard?src_type=internal&version=1&uin=934601686&card_type=group&source=external")];
  if(!url) {JBLog("bridge qq: url nil");return;}
  [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
  JBLog("bridge qq: handed to openURL");
 } @catch(NSException *exception) {
  JBLog("bridge qq threw %s: %s",exception.name.UTF8String,exception.reason.UTF8String);
 }
}

static void JBQQNoteCallback(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef info) {
 (void)center;(void)observer;(void)name;(void)object;(void)info;
 JBLog("bridge: qq note");JBOpenQQFromBridge();
}
static void JBSponsorNoteCallback(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef info) {
 (void)center;(void)observer;(void)name;(void)object;(void)info;
 JBLog("bridge: sponsor note");JBShowSponsorCard();
}
static void JBStartSettingsBridge(void) {
 CFNotificationCenterRef center=CFNotificationCenterGetDarwinNotifyCenter();
 CFNotificationCenterAddObserver(center,NULL,JBQQNoteCallback,JBCFStr("local.jibo.batteryicon/qq"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
 CFNotificationCenterAddObserver(center,NULL,JBSponsorNoteCallback,JBCFStr("local.jibo.batteryicon/sponsor"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
 JBLog("bridge: registered qq and sponsor notes");
}

static void JBReloadAdapter(void *context) {(void)context;JBReload();}
static void JBInstallAdapter(void *context) {(void)context;JBInstall();}
static void JBProbeAdapter(void *context) {(void)context;JBRunProbe();}
static void JBPreferencesChanged(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef info) {
 (void)center;(void)observer;(void)name;(void)object;(void)info;
 dispatch_async_f(dispatch_get_main_queue(),NULL,JBReloadAdapter);
}

/* 1.0.43#42：设置页「立即注销」经 Darwin 通知让 SpringBoard 侧兜底重启。
 * SB 进程内重启最可靠：优先私有 SBSRelaunchSpringBoard，不可用则 SIGKILL 自己，
 * launchd/backboardd 会自动拉起 SpringBoard（等同 respring）。 */
static void JBRespringDo(void *context) {
 (void)context;
 /* 1.0.44#41：SBSRelaunchSpringBoard 存在就先调（多数机型会同步触发重启、不返回）；
  * 但不能因它返回就跳过硬兜底——部分 iOS 版本该符号在 SB 进程内仅发异步请求甚至 no-op，
  * 会表现为「点了注销没反应」。因此无论 SBS 是否返回，最后都 SIGKILL 自身，
  * launchd/backboardd 会自动拉起 SpringBoard（等同 respring）；若 SBS 已在重启，
  * 本进程通常已退出，下面的 kill 不会产生额外影响。 */
 void *h=dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices",
                RTLD_NOW|RTLD_GLOBAL);
 if(h){
  typedef void (*JBSVoidFn)(void);
  JBSVoidFn fn=(JBSVoidFn)dlsym(h,"SBSRelaunchSpringBoard");
  if(fn){ JBLog("duo respring note -> SBSRelaunchSpringBoard"); fn(); }
 }
 JBLog("duo respring note -> kill self SIGKILL");
 kill(getpid(),SIGKILL);
}
static void JBRespringNoteCallback(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef info) {
 (void)center;(void)observer;(void)name;(void)object;(void)info;
 JBLog("duo respring note received");
 dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.5*NSEC_PER_SEC)),
                  dispatch_get_main_queue(),NULL,JBRespringDo);
}
static void JBLoadMain(void) {
 JBLog("==== load pid=%d",(int)getpid());
 JBKeysInit();JBDomainInit();
 JBLogClasses();
 JBSigLogClasses();
 JBCellLogClasses();
 JBWifLogClasses();
 JBHosts=[NSHashTable weakObjectsHashTable];
 JBSigHosts=[NSHashTable weakObjectsHashTable];
 JBCellHosts=[NSHashTable weakObjectsHashTable];
 JBWifHosts=[NSHashTable weakObjectsHashTable];
 JBReload(); JBInstall(); JBStartSettingsBridge();
 CFPropertyListRef diag=CFPreferencesCopyAppValue(JBCFStr("DiagBanner"),JBDomain);
 if(diag) {BOOL on=(CFGetTypeID(diag)==CFBooleanGetTypeID())&&CFBooleanGetValue(diag);CFRelease(diag);if(on) JBRunProbe();}
 CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,JBPreferencesChanged,JBChanged,NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
 CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,JBRespringNoteCallback,JBRespringNote,NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
 const double delays[]={1.0,4.0,10.0};
 for(unsigned i=0;i<sizeof(delays)/sizeof(delays[0]);i++)
  dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delays[i]*NSEC_PER_SEC)),dispatch_get_main_queue(),NULL,JBInstallAdapter);
}
static void JBLoadMainAdapter(void *context) {(void)context;JBLoadMain();}
/* 1.0.41：不再每次 respring 都 remove 日志——respring 前设置页写入的 [prefs] write
 * 记录会随文件一起被删，导致"改位置→注销→复原"永远抓不到现场。改为按大小轮转：
 * 超过 1.5MB 把当前日志改名 .prev（覆盖旧 .prev），新进程写新文件，保留上一轮现场。 */
static void JBLogRotateIfNeeded(void) {
 struct stat st;
 if(stat(JBLogPath,&st)==0 && st.st_size > 1536*1024) {
  char prev[sizeof(JBLogPath)+8];
  snprintf(prev,sizeof(prev),"%s.prev",JBLogPath);
  rename(JBLogPath,prev);
 }
}
__attribute__((constructor)) static void JBLoad(void) {
 @autoreleasepool {
  JBLogRotateIfNeeded();
  JBLog("==== constructor entered pid=%d ver=1.0.44 ====",(int)getpid());
  if(!objc_getClass("UIApplication")) {JBLog("UIApplication not ready, skip");return;}
  dispatch_async_f(dispatch_get_main_queue(),NULL,JBLoadMainAdapter);
 }
}
