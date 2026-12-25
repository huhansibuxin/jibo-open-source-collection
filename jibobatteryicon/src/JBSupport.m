#import "JBBridge.h"
#include <stdlib.h>
#include <spawn.h>
#include <dlfcn.h>

/* 运行时建自定义格子类（类数据不能落进 arm64e 旧 ABI 镜像，否则 readClass SIGBUS） */
extern int JBCellsInstall(void);
void JBSGridHookInstall(void);
void JBSweepCells(id controller);
static void JBSQueueSweep(id controller);

/* Preferences-side bridge.
 * 0.3.0: Preferences does no UIKit / CoreFoundation string work at all. On
 * 0.2.0 the QQ handler crashed inside CFStringGetLength (PAC-style SIGBUS) the
 * moment it handed a string from this dylib to NSURL, so the settings rows now
 * only post plain C-level Darwin notifications. SpringBoard's tweak (already
 * proven to load, hook and draw on this device) picks them up and does the UI.
 */
#import <objc/runtime.h>
#import <objc/message.h>
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>
#include <notify.h>
#include <stdarg.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#include <string.h>
#include <stdint.h>

static const char JBSLogPath[]="/var/mobile/Library/Logs/JiboBatteryIcon.log";
static const char JBSQQNote[]="local.jibo.batteryicon/qq";
static const char JBSSponsorNote[]="local.jibo.batteryicon/sponsor";
static const char JBSChangedNote[]="local.jibo.batteryicon/changed";
static const char JBSRespringNote[]="local.jibo.batteryicon/respring";
static const char JBSDomain[]="local.jibo.batteryicon";

static void JBSLog(const char *format,...) {
 FILE *file=fopen(JBSLogPath,"a");
 if(!file) return;
 time_t now=time(NULL);
 struct tm stamp;
 localtime_r(&now,&stamp);
 fprintf(file,"%04d-%02d-%02d %02d:%02d:%02d [prefs] ",stamp.tm_year+1900,stamp.tm_mon+1,stamp.tm_mday,stamp.tm_hour,stamp.tm_min,stamp.tm_sec);
 va_list args; va_start(args,format); vfprintf(file,format,args); va_end(args);
 fputc('\n',file); fclose(file);
}

static BOOL JBSIsKindOf(Class cls,const char *name) {
 for(Class walk=cls;walk;walk=class_getSuperclass(walk))
  if(strcmp(class_getName(walk),name)==0) return YES;
 return NO;
}

static void JBSPost(const char *note,const char *label) {
 int status=notify_post(note);
 JBSLog("%s tap status=%d",label,status);
}

static void JBSSponsorAction(id target,SEL command,id sender) {
 (void)command;(void)sender;
 JBSLog("sponsor tap target=%s",object_getClassName(target));
 JBSPost(JBSSponsorNote,"sponsor");
}

static void JBSGroupAction(id target,SEL command,id sender) {
 (void)command;(void)sender;
 JBSLog("qq tap target=%s",object_getClassName(target));
 JBSPost(JBSQQNote,"qq");
}


/* ---- 1.0.15 步进微调：设置页自己改偏好值再通知 SpringBoard ---------------
 * 规则不变：这里不建 ObjC 类、不把 ObjC 字符串交给 CoreFoundation，全部走
 * C 字符串 + CFStringCreateWithCString，最后只用 msgSend 调一次 reloadSpecifiers。
 */
static double JBSReadNumber(const char *key,double fallback) {
 CFStringRef k=CFStringCreateWithCString(NULL,key,kCFStringEncodingUTF8);
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 double result=fallback;
 if(k && domain) {
  CFPropertyListRef value=CFPreferencesCopyAppValue(k,domain);
  if(value) {
   if(CFGetTypeID(value)==CFStringGetTypeID()) {
    char buffer[40];
    if(CFStringGetCString((CFStringRef)value,buffer,sizeof buffer,kCFStringEncodingUTF8)) {
     char *end=NULL; double parsed=strtod(buffer,&end);
     if(end && *end=='\0' && isfinite(parsed)) result=parsed;
    }
   } else if(CFGetTypeID(value)==CFNumberGetTypeID()) {
    double parsed=0;
    if(CFNumberGetValue((CFNumberRef)value,kCFNumberDoubleType,&parsed) && isfinite(parsed)) result=parsed;
   }
   CFRelease(value);
  }
 }
 if(k) CFRelease(k);
 if(domain) CFRelease(domain);
 return result;
}
static void JBSWriteNumber(const char *key,double number) {
 char text[40];
 snprintf(text,sizeof text,"%.2f",number);
 size_t len=strlen(text);
 while(len>1 && text[len-1]=='0') text[--len]='\0';
 if(len>1 && text[len-1]=='.') text[--len]='\0';
 CFStringRef k=CFStringCreateWithCString(NULL,key,kCFStringEncodingUTF8);
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 CFStringRef value=CFStringCreateWithCString(NULL,text,kCFStringEncodingUTF8);
 if(k && domain && value) {
  CFPreferencesSetAppValue(k,value,domain);
  CFPreferencesAppSynchronize(domain);
  /* 1.0.41：写入后立即回读校验，区分"没写进 cfprefsd"与"写了但 SB 读不到"。 */
  CFPropertyListRef rb=CFPreferencesCopyAppValue(k,domain);
  if(rb) {
   char rbBuf[40]={0};
   double rbVal=0.0;
   if(CFGetTypeID(rb)==CFStringGetTypeID() &&
      CFStringGetCString((CFStringRef)rb,rbBuf,sizeof(rbBuf),kCFStringEncodingUTF8))
    rbVal=strtod(rbBuf,NULL);
   else if(CFGetTypeID(rb)==CFNumberGetTypeID())
    CFNumberGetValue((CFNumberRef)rb,kCFNumberDoubleType,&rbVal);
   JBSLog("write verify %s want=%s readback=%s ok=%d",key,text,rbBuf[0]?rbBuf:"(num)",
          (fabs(rbVal-atof(text))<0.005)?1:0);
   CFRelease(rb);
  } else {
   JBSLog("write verify %s want=%s readback=NULL ok=0",key,text);
  }
 }
 if(value) CFRelease(value);
 if(k) CFRelease(k);
 if(domain) CFRelease(domain);
 JBSLog("write %s=%s",key,text);
}
/* 只声明，不实现：拿到 reloadSpecifiers 的方法签名，避免函数指针强转 */
@interface NSObject (JBSReloadRows)
- (void)reloadSpecifiers;
@end
/* 同理只声明不实现：拿到 title / UTF8String 的签名，避免函数指针强转 */
@interface NSObject (JBSTitleBits)
- (id)title;
- (const char *)UTF8String;
@end
/* 当前所在页：0=hub 分组主页，1=电池子页，2=信号子页。
 * 子页内写偏好后只能 reloadData，不能 reloadSpecifiers（那会从主 plist 重载回 hub）。 */
static int JBSCurrentPage=0;
static void JBSReloadRows(id target) {
 if(!target) return;
 /* 1.0.33 第四轮：主 plist 已合并 hub+电池+信号共 45 项，所有页都只刷新当前筛选
  * 结果（tableView reloadData）。绝不能调 reloadSpecifiers——那会从主 plist 重新加载
  * 完整 45 项，冲掉 jbPage 筛选，把电池/信号项直接铺到 hub 页。 */
 id table=nil;
 SEL tv=sel_registerName("tableView");
 if([target respondsToSelector:tv]) table=((id(*)(id,SEL))objc_msgSend)(target,tv);
 if(!table) {
  SEL tb=sel_registerName("table");
  if([target respondsToSelector:tb]) table=((id(*)(id,SEL))objc_msgSend)(target,tb);
 }
 if(table) {
  SEL rd=sel_registerName("reloadData");
  if([table respondsToSelector:rd]) ((void(*)(id,SEL))objc_msgSend)(table,rd);
 }
}
static void JBSWriteInt(const char *key,int value) {
 CFStringRef k=CFStringCreateWithCString(NULL,key,kCFStringEncodingUTF8);
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 if(k && domain) {
  int raw=value;
  CFNumberRef number=CFNumberCreate(NULL,kCFNumberIntType,&raw);
  if(number) {
   CFPreferencesSetAppValue(k,number,domain);
   CFPreferencesAppSynchronize(domain);
   CFRelease(number);
  }
 }
 if(k) CFRelease(k);
 if(domain) CFRelease(domain);
 JBSLog("write %s=%d",key,value);
}
static void JBSAdjust(const char *key,double delta,double low,double high,double fallback) {
 double current=JBSReadNumber(key,fallback);
 double next=current+delta;
 if(next<low) next=low;
 if(next>high) next=high;
 if(fabs(next-current)<0.0005) return;
 JBSWriteNumber(key,next);
}

static void JBSStepAction(id target,SEL command,id sender) {
 (void)sender;
 const char *name=sel_getName(command);
 if(strcmp(name,"jbBattery014Left:")==0) JBSAdjust("OffsetX",-0.1,-40.0,40.0,0.0);
 else if(strcmp(name,"jbBattery014Right:")==0) JBSAdjust("OffsetX",0.1,-40.0,40.0,0.0);
 else if(strcmp(name,"jbBattery014Up:")==0) JBSAdjust("OffsetY",0.1,-40.0,40.0,4.3);
 else if(strcmp(name,"jbBattery014Down:")==0) JBSAdjust("OffsetY",-0.1,-40.0,40.0,4.3);
 else if(strcmp(name,"jbBattery014FontMinus:")==0) JBSAdjust("FontCap",-0.2,7.5,9.5,8.9);
 else if(strcmp(name,"jbBattery014FontPlus:")==0) JBSAdjust("FontCap",0.2,7.5,9.5,8.9);
 JBSLog("step %s",name);
 notify_post(JBSChangedNote);
 JBSReloadRows(target);
}

static void JBSResetAction(id target,SEL command,id sender) {
 (void)command;(void)sender;
 JBSWriteNumber("OffsetX",0.0);
 JBSWriteNumber("OffsetY",4.3);
 JBSWriteNumber("FontCap",8.9);
 JBSWriteNumber("BatteryScale",1.0);
 JBSWriteNumber("SignalScale",1.0);
 JBSWriteNumber("BatteryOffsetX",0.0);
 JBSWriteNumber("BatteryOffsetY",0.0);
 JBSWriteNumber("SignalOffsetX",0.0);
 JBSWriteNumber("SignalOffsetY",0.0);
 JBSWriteNumber("CellularOffsetX",0.0);
 JBSWriteNumber("CellularOffsetY",0.0);
 JBSWriteNumber("WifiScale",1.0);
 JBSWriteNumber("WifiOffsetX",0.0);
 JBSWriteNumber("WifiOffsetY",0.0);
 JBSWriteNumber("AnimSpeed",1.0);
 JBSWriteInt("IconShape",0);
 JBSWriteInt("Theme",0);
 JBSWriteInt("StrokeWeight",1);
 JBSWriteInt("SignalShape",0);
 JBSWriteInt("SignalMode",-1);
 JBSWriteInt("WifiShape",0);
 notify_post(JBSChangedNote);
 JBSReloadRows(target);
}

/* 1.0.43#38：写 CFBoolean（开关类偏好与 PSSwitchCell 类型一致，SB JBBoolPref 可读）。 */
static void JBSWriteBool(const char *key,int value) {
 CFStringRef k=CFStringCreateWithCString(NULL,key,kCFStringEncodingUTF8);
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 if(k && domain) {
  CFBooleanRef b=value?kCFBooleanTrue:kCFBooleanFalse;
  CFPreferencesSetAppValue(k,b,domain);
  CFPreferencesAppSynchronize(domain);
 }
 if(k) CFRelease(k);
 if(domain) CFRelease(domain);
 JBSLog("write %s=%s",key,value?"true":"false");
}

/* 写字符串偏好（通用桥接，供设置页文本类偏好使用）。 */
static void JBSWriteString(const char *key,const char *value) {
 CFStringRef k=CFStringCreateWithCString(NULL,key,kCFStringEncodingUTF8);
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 CFStringRef v=CFStringCreateWithCString(NULL,value?value:"",kCFStringEncodingUTF8);
 if(k && domain && v) {
  CFPreferencesSetAppValue(k,v,domain);
  CFPreferencesAppSynchronize(domain);
 }
 if(v) CFRelease(v);
 if(k) CFRelease(k);
 if(domain) CFRelease(domain);
 JBSLog("write %s=%s",key,value?value:"");
}

/* 对外桥接：JBGridCells.m 写字符串偏好。 */
void JBBridgeWriteString(const char *key,const char *value) {
 JBSWriteString(key,value);
}

/* 1.0.43#38：Duo 分组「恢复默认」——只重置 Duo 外观/增强/位置/颜色，保留 DuoEnabled
 * 总开关（与主页「恢复默认外观与位置」不碰总开关的策略一致）。 */
static void JBSDuoResetAction(id target,SEL command,id sender) {
 (void)command;(void)sender;
 JBSWriteNumber("DuoScale",1.0);
 JBSWriteNumber("DuoOffsetX",0.0);
 JBSWriteNumber("DuoOffsetY",0.0);
 JBSWriteNumber("DuoCenterX",0.0);
 JBSWriteNumber("DuoCenterY",0.0);
 JBSWriteInt("DuoNumPos",0);
 JBSWriteNumber("DuoFontScale",1.0);
 JBSWriteBool("DuoBolt",0);
 JBSWriteBool("DuoStateColor",0);
 JBSWriteBool("DuoNetType",0);
 JBSWriteBool("DuoAirplane",1);
 JBSWriteInt("DuoColorMode",0);
 JBSWriteBool("DuoAdaptiveColor",1);
 notify_post(JBSChangedNote);
 JBSLog("duo reset to defaults");
 JBSReloadRows(target);
}

/* 1.0.43#38：Duo 分组「立即注销」。iOS SDK 把 system() 标为 unavailable，改用
 * posix_spawn（竞品 DuoBar 真机验证）：优先 sbreload，失败再 killall -9 SpringBoard。
 * 同时尝试 /var/jb（rootless/roothide 兼容）与 /usr/bin（系统）路径，覆盖无根/隐根。
 * 不 waitpid：异步拉起，避免阻塞 Preferences 主线程。 */
static int JBSRespringSpawn(const char *path,char *const argv[]) {
 pid_t pid=0;
 int rc=posix_spawn(&pid,path,NULL,NULL,argv,NULL);
 JBSLog("duo spawn %s rc=%d pid=%d",path,rc,(int)pid);
 return rc;
}

/* 1.0.43#42：旧实现只靠外部 sbreload/killall，rootless/隐根若未装这些命令行工具，
 * posix_spawn 直接 ENOENT，按钮点了无反应（真机反馈"注销按钮不生效"）。
 * 新增不依赖外部二进制的通路：SpringBoardServices 私有 SBSRelaunchSpringBoard、
 * UIApplication _relaunchSpringBoard；并先 endEditing 提交 PSEditTextCell 文本
 * （自定义 hex 未收键盘时不会写盘，导致选了自定义色仍读到默认白）。 */
static void JBSEndEditing(void) {
 Class appCls=objc_getClass("UIApplication");
 if(!appCls) return;
 id app=((id(*)(id,SEL))objc_msgSend)(appCls,sel_registerName("sharedApplication"));
 if(!app) return;
 SEL send=sel_registerName("sendAction:to:from:forEvent:");
 if(!((BOOL(*)(id,SEL,SEL))objc_msgSend)(app,sel_registerName("respondsToSelector:"),send)) return;
 ((void(*)(id,SEL,SEL,id,id,id))objc_msgSend)(app,send,
   sel_registerName("resignFirstResponder"),nil,nil,nil);
}

static int JBSRelaunchViaSBS(void) {
 void *h=dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices",
                RTLD_NOW|RTLD_GLOBAL);
 if(!h) h=dlopen("SpringBoardServices",RTLD_NOW|RTLD_GLOBAL);
 if(!h){
  const char *err=dlerror();
  JBSLog("duo respring sbs dlopen failed: %s",err?err:"?");
  return -1;
 }
 typedef void (*JBSVoidFn)(void);
 JBSVoidFn fn=(JBSVoidFn)dlsym(h,"SBSRelaunchSpringBoard");
 if(!fn){ JBSLog("duo respring sbs symbol missing"); return -2; }
 fn();
 JBSLog("duo respring via SBSRelaunchSpringBoard");
 return 0;
}

static int JBSRelaunchViaUIApp(void) {
 Class appCls=objc_getClass("UIApplication");
 if(!appCls) return -1;
 id app=((id(*)(id,SEL))objc_msgSend)(appCls,sel_registerName("sharedApplication"));
 if(!app) return -2;
 SEL rel=sel_registerName("_relaunchSpringBoard");
 if(!((BOOL(*)(id,SEL,SEL))objc_msgSend)(app,sel_registerName("respondsToSelector:"),rel)) return -3;
 ((void(*)(id,SEL))objc_msgSend)(app,rel);
 JBSLog("duo respring via UIApplication _relaunchSpringBoard");
 return 0;
}

/* 延迟 0.4s 执行：给 endEditing 触发的偏好写盘 + Darwin 通知留时间。
 * 1.0.44#41：各通路不再「成功即 return」——SBS/UIApp 在 Preferences 进程可能只是
 * no-op，若提前返回会跳过 killall 硬兜底，表现为按钮无反应。这里依次尝试全部手段，
 * 最后用 killall -9 SpringBoard 兜底（SB 侧收到 Darwin 通知也会自行 SIGKILL）。 */
static void JBSRespringDo(void *context) {
 (void)context;
 JBSRelaunchViaSBS();
 JBSRelaunchViaUIApp();
 int ok=0;
 static const char *sbreloadPaths[]={"/var/jb/usr/bin/sbreload","/usr/bin/sbreload",
                                     "/var/jb/usr/local/bin/sbreload",NULL};
 char *sbreloadArgv[]={(char*)"sbreload",NULL};
 for(int i=0;sbreloadPaths[i];i++){
  if(JBSRespringSpawn(sbreloadPaths[i],sbreloadArgv)==0){ok=1;break;}
 }
 if(!ok){
  static const char *killallPaths[]={"/var/jb/usr/bin/killall","/usr/bin/killall",
                                    "/var/jb/usr/local/bin/killall",NULL};
  char *killallArgv[]={(char*)"killall",(char*)"-9",(char*)"SpringBoard",NULL};
  for(int i=0;killallPaths[i];i++){
   if(JBSRespringSpawn(killallPaths[i],killallArgv)==0){ok=1;break;}
  }
 }
 JBSLog("duo respring spawn fallback ok=%d",ok);
}

static void JBSDuoRespringAction(id target,SEL command,id sender) {
 (void)target;(void)command;(void)sender;
 JBSLog("duo respring requested");
 JBSEndEditing();
 /* 通知 SpringBoard 侧兜底重启（SB 进程内重启最可靠，见 JBTweak.m 注册） */
 notify_post(JBSRespringNote);
 dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),
                  dispatch_get_main_queue(),NULL,JBSRespringDo);
}

/* 选项子页（PSListItemsController）写完值不一定发通知，这里在「我们自己的页面」
 * 重新出现时补发一次。标题用 C 字符串比较，避免把 ObjC 字面量交给 CoreFoundation。 */
static IMP JBSOrigWillAppear;
/* 1.0.30 自定义格子控件要拿它弹输入框 / 刷新页面；assign，不持有 */
static __unsafe_unretained id JBSController;
static BOOL JBSIsOurPage(id self) {
 if(![self respondsToSelector:sel_registerName("title")]) return NO;
 id title=[self title];
 Class stringClass=objc_getClass("NSString");
 if(!stringClass || ![title isKindOfClass:stringClass]) return NO;
 const char *text=[title UTF8String];
 if(!text) return NO;
 /* 1.0.33 hub 重构：主名「季伯状态栏」，子页标题「电池图标」「信号图标」；
  * 保留旧名「季伯电池图标」与历史子页名兼容，避免白名单漏匹配。 */
 static const char *titles[]={"季伯状态栏","季伯电池图标","电池图标","信号图标",
                              "WiFi 图标",
                              "图标形状","填充颜色","描边粗细","弹窗停留时长"};
 for(unsigned i=0;i<sizeof(titles)/sizeof(titles[0]);i++)
  if(strcmp(text,titles[i])==0) return YES;
 return NO;
}
/* 1.0.33 第四轮点击修复（第三份真机日志定位）：动态 loadSpecifiersFromPlistName:
 * bundle: 在 PSListItemsController 上始终返回 0（即便子 plist 字节已写入沙盒 tmp
 * 临时 bundle、pathForResource 与字典解析都成功），私有 +[PSSpecifier
 * specifierWithDictionary:] 在 iOS16.5 也不存在（responds=0）。改为把电池(31)/信号(7)
 * 子项直接合并进主 plist 的 items/entry.items（每项带 jbPage 标记 0=hub/1=电池/2=信号），
 * 由 PreferenceLoader/PSListController 原生一次性构造全部 45 个 specifier；运行时把完整
 * 数组用关联对象挂在 controller 上缓存（随 controller 释放，避免全局指针复用），换页只在
 * 缓存里按 jbPage 筛选后 setSpecifiers，不读文件、不调动态加载、不做私有转换。 */
static const char JBSAllSpecsAssocKey;
static NSArray *JBSAllSpecsFor(id controller) {
 if(!controller) return nil;
 NSArray *all=objc_getAssociatedObject(controller,&JBSAllSpecsAssocKey);
 if([all isKindOfClass:[NSArray class]] && all.count>0) return all;
 SEL gs=sel_registerName("specifiers");
 if(![controller respondsToSelector:gs]) return nil;
 NSArray *cur=((NSArray*(*)(id,SEL))objc_msgSend)(controller,gs);
 if(![cur isKindOfClass:[NSArray class]] || cur.count==0) return nil;
 objc_setAssociatedObject(controller,&JBSAllSpecsAssocKey,cur,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 JBSLog("capture all specs=%lu",(unsigned long)cur.count);
 return cur;
}
static int JBSSpecPage(id spec) {
 if(!spec) return 0;
 SEL k=sel_registerName("propertyForKey:");
 if(![spec respondsToSelector:k]) return 0;
 id v=((id(*)(id,SEL,id))objc_msgSend)(spec,k,[NSString stringWithUTF8String:"jbPage"]);
 if([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v intValue];
 return 0;
}
static NSArray *JBSFilterPage(id controller,int page) {
 NSArray *all=JBSAllSpecsFor(controller);
 NSMutableArray *out=[NSMutableArray array];
 if(!all) return out;
 for(id spec in all)
  if(JBSSpecPage(spec)==page) [out addObject:spec];
 return out;
}
static void JBSApplyPage(id controller,int page) {
 if(!controller) return;
 NSArray *specs=JBSFilterPage(controller,page);
 if(specs.count==0) { JBSLog("apply page=%d FAILED: 0 specs",page); return; }
 JBSCurrentPage=page;
 SEL setSpecs=sel_registerName("setSpecifiers:");
 if([controller respondsToSelector:setSpecs])
  ((void(*)(id,SEL,id))objc_msgSend)(controller,setSpecs,specs);
 const char *title=(page==1)?"电池图标":(page==2?"信号图标":(page==3?"WiFi 图标":(page==4?"蜂窝图标":(page==5?"Duo 三合一":"季伯状态栏"))));
 SEL setTitle=sel_registerName("setTitle:");
 if([controller respondsToSelector:setTitle])
  ((void(*)(id,SEL,id))objc_msgSend)(controller,setTitle,[NSString stringWithUTF8String:title]);
 id table=nil;
 SEL tv=sel_registerName("tableView");
 if([controller respondsToSelector:tv]) table=((id(*)(id,SEL))objc_msgSend)(controller,tv);
 if(!table) {
  SEL tb=sel_registerName("table");
  if([controller respondsToSelector:tb]) table=((id(*)(id,SEL))objc_msgSend)(controller,tb);
 }
 if(table) {
  SEL rd=sel_registerName("reloadData");
  if([table respondsToSelector:rd]) ((void(*)(id,SEL))objc_msgSend)(table,rd);
  SEL li=sel_registerName("layoutIfNeeded");
  if([table respondsToSelector:li]) ((void(*)(id,SEL))objc_msgSend)(table,li);
 }
 JBSLog("apply page=%d specs=%lu",page,(unsigned long)specs.count);
}
/* 延迟兜底：个别 PSListItemsController 在 viewWillAppear 时 specifiers 尚未加载完，
 * 250ms 后再抓一次；若同步阶段已缓存则直接返回，不打断当前页。 */
static void JBSDeferredCapture(void *ctx) {
 (void)ctx;
 id controller=JBSController;
 if(!controller) return;
 if(objc_getAssociatedObject(controller,&JBSAllSpecsAssocKey)) return;
 JBSAllSpecsFor(controller);
 JBSApplyPage(controller,JBSCurrentPage);
}
/* cellForRow 渲染钩子的最终保险：系统若在 viewWillAppear 之后才加载/重载主 plist，
 * controller.specifiers 会变回完整 45 项（出现不属于当前页的 jbPage）。检测到这种错位时
 * 异步到下一个 runloop 重新应用当前页，避免在 cellForRow 调用栈内 setSpecifiers/reloadData
 * 造成 tableView 重入。正常已过滤状态下每次只做一次轻量遍历，不调度。 */
static BOOL JBSEnsureScheduled=NO;
static void JBSEnsureApply(void *ctx) {
 (void)ctx;
 JBSEnsureScheduled=NO;
 id controller=JBSController;
 if(!controller) return;
 JBSApplyPage(controller,JBSCurrentPage);
}
void JBSEnsureFiltered(void *controllerPtr) {
 id controller=controllerPtr?(__bridge id)controllerPtr:JBSController;
 if(!controller || !JBSIsOurPage(controller)) return;
 SEL gs=sel_registerName("specifiers");
 if(![controller respondsToSelector:gs]) return;
 NSArray *cur=((NSArray*(*)(id,SEL))objc_msgSend)(controller,gs);
 if(![cur isKindOfClass:[NSArray class]] || cur.count==0) return;
 int page=JBSCurrentPage;
 SEL pk=sel_registerName("propertyForKey:");
 BOOL mismatch=NO;
 int pc[5]={0,0,0,0,0};
 for(id spec in cur) {
  if(![spec respondsToSelector:pk]) continue;
  id v=((id(*)(id,SEL,id))objc_msgSend)(spec,pk,[NSString stringWithUTF8String:"jbPage"]);
  if([v isKindOfClass:[NSNumber class]]) {
   int pg=[(NSNumber *)v intValue];
   if(pg>=0 && pg<5) pc[pg]++;
   if(pg!=page) mismatch=YES;
  }
 }
 if(!mismatch || JBSEnsureScheduled) return;
 JBSController=controller;
 JBSEnsureScheduled=YES;
 JBSLog("ensure mismatch page=%d cur=%lu cls=%s pages={0:%d,1:%d,2:%d,3:%d,4:%d} -> schedule reapply",
        page,(unsigned long)cur.count,class_getName(object_getClass(controller)),
        pc[0],pc[1],pc[2],pc[3],pc[4]);
 dispatch_async_f(dispatch_get_main_queue(),NULL,JBSEnsureApply);
}
static void JBSWillAppear(id self,SEL command,BOOL animated) {
 /* 保险：万一原始 IMP 被记成了自己，绝不再调一次，否则无限递归直到爆栈 */
 if(JBSOrigWillAppear && JBSOrigWillAppear!=(IMP)JBSWillAppear)
  ((void(*)(id,SEL,BOOL))JBSOrigWillAppear)(self,command,animated);
 if(JBSIsOurPage(self)) {
  JBSController=self;
  notify_post(JBSChangedNote);
  /* 同一 controller 内 setSpecifiers 切子页不触发 viewWillAppear；这里只在页面真正
   * 重新出现（首次进入 / 后台返回 / 系统重建）时触发。若静态页号停在子页而 controller
   * 已被系统重建，统一回 hub，避免页号与实际 specifiers 不一致。 */
  if(JBSCurrentPage!=0) JBSCurrentPage=0;
  JBSApplyPage(self,JBSCurrentPage);
  dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(250*NSEC_PER_MSEC)),
                   dispatch_get_main_queue(),NULL,JBSDeferredCapture);
  JBSQueueSweep(self);
  JBSLog("page appear -> apply page=%d",JBSCurrentPage);
 }
}
static void JBSInstallSwizzle(Class cls) {
 /* 1.0.17：这里只装一次。构造器 + 1/3/8 秒三次重试都会调 JBSInstall，
  * 第二次进来时方法已经是 JBSWillAppear，再"保存原始实现"就把自己存成了
  * 原始实现，点开设置页立刻无限递归爆栈（Preferences-2026-12-04-215828 那条崩）。 */
 static BOOL installed=NO;
 if(installed) return;
 SEL sel=sel_registerName("viewWillAppear:");
 Method method=class_getInstanceMethod(cls,sel);
 if(!method) {JBSLog("swizzle: viewWillAppear missing");return;}
 IMP original=method_getImplementation(method);
 if(original==(IMP)JBSWillAppear) {installed=YES;JBSLog("swizzle: already ours, skip");return;}
 if(class_addMethod(cls,sel,(IMP)JBSWillAppear,method_getTypeEncoding(method))) {
  JBSOrigWillAppear=original;
 } else {
  IMP previous=method_setImplementation(method,(IMP)JBSWillAppear);
  if(!previous||previous==(IMP)JBSWillAppear) {
   method_setImplementation(method,original);
   JBSLog("swizzle: refused, original unknown");
   return;
  }
  JBSOrigWillAppear=previous;
 }
 installed=YES;
 JBSLog("swizzle: viewWillAppear installed once");
}
/* ---- 1.0.18 选项子页：一行一个值，点完写偏好、发通知、自动返回 -------------
 * 原先用 PSListItemsController，在这台机器的 Preferences 上整页渲染成空白，
 * 改成普通 PSButtonCell（赞助按钮同款，确定能显示），每个按钮绑一个选择器。
 */
typedef struct { const char *selector; const char *key; int value; } JBSChoice;
static const JBSChoice JBSChoices[] = {
 {"jbBattery014Shape0:","IconShape",0}, {"jbBattery014Shape1:","IconShape",1},
 {"jbBattery014Shape2:","IconShape",2}, {"jbBattery014Shape3:","IconShape",3},
 {"jbBattery014Shape4:","IconShape",4},
 {"jbBattery014Shape5:","IconShape",5}, {"jbBattery014Shape6:","IconShape",6},
 {"jbBattery014Shape7:","IconShape",7},
 {"jbBattery014Shape8:","IconShape",8}, {"jbBattery014Shape9:","IconShape",9},
 {"jbBattery014Theme0:","Theme",0}, {"jbBattery014Theme1:","Theme",1},
 {"jbBattery014Theme2:","Theme",2}, {"jbBattery014Theme3:","Theme",3},
 {"jbBattery014Theme4:","Theme",4},
 {"jbBattery014Theme5:","Theme",5},
 {"jbBattery014Stroke0:","StrokeWeight",0}, {"jbBattery014Stroke1:","StrokeWeight",1},
 {"jbBattery014Stroke2:","StrokeWeight",2},
};
static void JBSSetChoiceAction(id target,SEL command,id sender) {
 (void)sender;
 const char *name=sel_getName(command);
 for(unsigned i=0;i<sizeof(JBSChoices)/sizeof(JBSChoices[0]);i++) {
  if(strcmp(name,JBSChoices[i].selector)!=0) continue;
  JBSWriteInt(JBSChoices[i].key,JBSChoices[i].value);
  notify_post(JBSChangedNote);
  JBSLog("choice %s=%d",JBSChoices[i].key,JBSChoices[i].value);
  JBSReloadRows(target);
  return;
 }
 JBSLog("choice: unknown selector %s",name);
}

static void JBSInstall(void) {
 Class cls=objc_getClass("PSListController");
 if(!cls || !JBSIsKindOf(cls,"UIViewController")) {JBSLog("install: PSListController missing");return;}
 BOOL sponsor=class_addMethod(cls,sel_registerName("jbBattery014Sponsor:"),(IMP)JBSSponsorAction,"v@:@");
 BOOL group=class_addMethod(cls,sel_registerName("jbBattery014QQ:"),(IMP)JBSGroupAction,"v@:@");
 const char *steps[]={"jbBattery014Left:","jbBattery014Right:","jbBattery014Up:","jbBattery014Down:",
                      "jbBattery014FontMinus:","jbBattery014FontPlus:"};
 int added=0;
 for(unsigned i=0;i<sizeof(steps)/sizeof(steps[0]);i++)
  if(class_addMethod(cls,sel_registerName(steps[i]),(IMP)JBSStepAction,"v@:@")) added++;
 BOOL reset=class_addMethod(cls,sel_registerName("jbBattery014Reset:"),(IMP)JBSResetAction,"v@:@");
 BOOL duoReset=class_addMethod(cls,sel_registerName("jbDuoReset:"),(IMP)JBSDuoResetAction,"v@:@");
 BOOL duoRespring=class_addMethod(cls,sel_registerName("jbDuoRespring:"),(IMP)JBSDuoRespringAction,"v@:@");
 int choices=0;
 for(unsigned i=0;i<sizeof(JBSChoices)/sizeof(JBSChoices[0]);i++)
  if(class_addMethod(cls,sel_registerName(JBSChoices[i].selector),(IMP)JBSSetChoiceAction,"v@:@")) choices++;
 int cells=JBCellsInstall();
 JBSGridHookInstall();
 JBSLog("install: cells=%d",cells);
 JBSLog("install: sponsor=%d qq=%d steps=%d reset=%d choices=%d duoReset=%d duoRespring=%d",
        (int)sponsor,(int)group,added,(int)reset,choices,(int)duoReset,(int)duoRespring);
 JBSInstallSwizzle(cls);
}

static void JBSSweep(void *context) {
 id controller=(__bridge id)context;
 @autoreleasepool { JBSweepCells(controller); }
}
static void JBSQueueSweep(id controller) {
 if(!controller) return;
 const int64_t delays[]={0,150,600};
 for(unsigned i=0;i<sizeof(delays)/sizeof(delays[0]);i++)
  dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,delays[i]*NSEC_PER_MSEC),
                   dispatch_get_main_queue(),(void *)CFBridgingRetain(controller),JBSSweep);
}
static void JBSInstallRetry(void *context) {
 (void)context;
 @autoreleasepool { JBSInstall(); }
}

static void JBSupportInitializeOnMain(void *context) {
 (void)context;
 @autoreleasepool {
  JBSInstall();
  const int delays[]={1,3,8};
  for(unsigned i=0;i<sizeof(delays)/sizeof(delays[0]);i++)
   dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,(int64_t)delays[i]*NSEC_PER_SEC),dispatch_get_main_queue(),NULL,JBSInstallRetry);
 }
}

__attribute__((constructor)) static void JBSupportLoad(void) {
 /* C-only dispatch here: no ObjC messaging, strings, blocks or app queries. */
 JBSLog("prefs dylib constructor pid=%d",(int)getpid());
 /* 同步建类：plist 里的 cell 名要能在页面加载前解析到 */
 JBSLog("cells install sync=%d",JBCellsInstall());
 dispatch_async_f(dispatch_get_main_queue(),NULL,JBSupportInitializeOnMain);
}

/* ---- 1.0.30 自定义格子控件的桥 ---- */
void JBBridgeLog(const char *fmt, ...) {
 char buffer[512];
 va_list ap;
 va_start(ap,fmt);
 vsnprintf(buffer,sizeof buffer,fmt,ap);
 va_end(ap);
 JBSLog("%s",buffer);
}

void *JBBridgeControllerRaw(void) { return (__bridge void *)JBSController; }

/* 1.0.33 点击修复：cellForRow / willDisplayCell / sweep 钩子在渲染时把真实
 * controller 回传。PSListItemsController 可能重写 viewWillAppear:，导致只在
 * viewWillAppear 里赋值的 JBSController 一直为 nil、JBSSwitchPage 首行 return，
 * 表现为 hub 卡片点了没反应。这里用 JBSIsOurPage 白名单过滤，避免被其它设置页覆盖。 */
void JBSSetControllerRaw(void *controller) {
 if(!controller) return;
 id c=(__bridge id)controller;
 if(JBSIsOurPage(c)) JBSController=c;
}

/* 1.0.33 第四轮点击修复（第三份真机日志定位）：动态 loadSpecifiersFromPlistName:
 * bundle: 在 PSListItemsController 上始终返回 0（即便子 plist 字节已写入沙盒 tmp
 * 临时 bundle、pathForResource 与字典解析都成功），私有 +[PSSpecifier
 * specifierWithDictionary:] 在 iOS16.5 也不存在（responds=0）。子项已合并进主 plist
 * （items/entry.items 各 45 项，jbPage 标记 0=hub/1=电池/2=信号），完整 specifier 由
 * 系统原生构造并在 JBSAllSpecsFor 缓存；这里只按 jbPage 筛选后 setSpecifiers，不再读
 * 文件、不调动态加载、不做私有转换。 */
void JBSSwitchPage(int page) {
 __unsafe_unretained id controller=JBSController;
 if(!controller) { JBSLog("switch page %d ABORT: JBSController nil",page); return; }
 JBSApplyPage(controller,page);
}

int JBBridgeReadInt(const char *key, int fallback) {
 if(!key || !*key) return fallback;
 CFStringRef k=CFStringCreateWithCString(NULL,key,kCFStringEncodingUTF8);
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 int result=fallback;
 if(k && domain) {
  CFPropertyListRef value=CFPreferencesCopyAppValue(k,domain);
  if(value) {
   if(CFGetTypeID(value)==CFNumberGetTypeID()) {
    int parsed=fallback;
    if(CFNumberGetValue((CFNumberRef)value,kCFNumberIntType,&parsed)) result=parsed;
   } else if(CFGetTypeID(value)==CFStringGetTypeID()) {
    char buffer[40];
    if(CFStringGetCString((CFStringRef)value,buffer,sizeof buffer,kCFStringEncodingUTF8))
     result=atoi(buffer);
   } else if(CFGetTypeID(value)==CFBooleanGetTypeID()) {
    result=CFBooleanGetValue((CFBooleanRef)value)?1:0;
   }
   CFRelease(value);
  }
 }
 if(k) CFRelease(k);
 if(domain) CFRelease(domain);
 return result;
}

double JBBridgeReadNumber(const char *key, double fallback) {
 return JBSReadNumber(key,fallback);
}

/* 读字符串偏好。调用方提供 out 缓冲，无堆分配；缺失/类型不符时先填 fallback。 */
void JBBridgeReadString(const char *key,char *out,size_t outSize,const char *fallback) {
 if(!out || outSize==0) return;
 out[0]='\0';
 if(fallback){ strncpy(out,fallback,outSize-1); out[outSize-1]='\0'; }
 if(!key || !*key) return;
 CFStringRef k=CFStringCreateWithCString(NULL,key,kCFStringEncodingUTF8);
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 if(k && domain) {
  CFPropertyListRef value=CFPreferencesCopyAppValue(k,domain);
  if(value && CFGetTypeID(value)==CFStringGetTypeID()) {
   CFStringGetCString((CFStringRef)value,out,outSize,kCFStringEncodingUTF8);
  }
  if(value) CFRelease(value);
 }
 if(k) CFRelease(k);
 if(domain) CFRelease(domain);
}

void JBBridgeWriteInt(const char *key, int value) {
 JBSWriteInt(key,value);
}

/* 写真正的 CFBoolean：PSSwitchCell 与 SB 侧 JBBoolPref 都按布尔类型读取，
 * 不能用 WriteInt 写整数 1（CFNumber 会被 JBBoolPref 当成非布尔而回退 NO）。 */
void JBBridgeWriteBool(const char *key, int value) {
 CFStringRef k=CFStringCreateWithCString(NULL,key,kCFStringEncodingUTF8);
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 if(k && domain) {
  CFBooleanRef b=value?kCFBooleanTrue:kCFBooleanFalse;
  CFPreferencesSetAppValue(k,b,domain);
  CFPreferencesAppSynchronize(domain);
 }
 if(k) CFRelease(k);
 if(domain) CFRelease(domain);
 JBSLog("write %s=%s",key,value?"true":"false");
}

void JBBridgeWriteNumber(const char *key, double value) {
 JBSWriteNumber(key,value);
}

void JBBridgeCommit(void) {
 notify_post(JBSChangedNote);
 JBSReloadRows(JBSController);
}

/* 强制从 cfprefsd / 磁盘刷新本域偏好：设置页首次决定「单卡/双卡」默认值前，
 * 要读到 SpringBoard 侧刚写入的 DeviceDualSIM（跨进程 CFPreferences 缓存）。 */
void JBBridgeSync(void) {
 CFStringRef domain=CFStringCreateWithCString(NULL,JBSDomain,kCFStringEncodingUTF8);
 if(domain) {
  CFPreferencesAppSynchronize(domain);
  CFRelease(domain);
 }
}
