#import <Foundation/Foundation.h>
#import <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#import "../Engine/JBSTranslator.h"
#import "../Sources/JBSSettings.h"
static NSUInteger checks;
#define CHECK(x) do { checks++; if (!(x)) { fprintf(stderr,"FAILED line %d: %s\n",__LINE__,#x); exit(1); } } while(0)
static NSData *JSON(id x) { return [NSJSONSerialization dataWithJSONObject:x options:0 error:NULL]; }
/// Free-only fallback order: Bing, MyMemory.
static NSArray *allHosts;
static NSMutableArray *trace;
static _Atomic(NSInteger) successIndex;
static NSString *const JBSBingHost=@"cn.bing.com";
static _Atomic(BOOL) bingSuccess;
static _Atomic(BOOL) stalled;
@interface JBSTranslator (TestConfig)
- (NSURLSessionConfiguration *)sessionConfiguration;
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler;
@end
@interface JBSOfflineProtocol : NSURLProtocol
- (void)deliver;
@end
static JBSOfflineProtocol *held;
@implementation JBSOfflineProtocol
// Catch every HTTP(S) request, not just known providers. Never use live network.
+ (BOOL)canInitWithRequest:(NSURLRequest *)r { return [@[@"http",@"https"] containsObject:r.URL.scheme.lowercaseString]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }
- (void)startLoading {
    @synchronized(JBSOfflineProtocol.class) { [trace addObject:self.request.URL.host ?: @"UNKNOWN"]; if (stalled) { held=self; return; } }
    [self deliver];
}
- (void)deliver {
    if ([self.request.URL.host isEqualToString:JBSBingHost]) {
        BOOL okB=bingSuccess;
        NSData *payload; NSString *ctype=@"application/json";
        if ([self.request.URL.path isEqualToString:@"/translator"]) {
            NSString *html=@"<html><script>IG:\"129659C8E61D4EBC9142AC270302DC1F\";var params_AbusePreventionHelper = [1797754680492,\"FI_AMbFTQam639sWpb4RgBbJpEJYyjFX\",3600000];</script></html>";
            payload=[html dataUsingEncoding:NSUTF8StringEncoding]; ctype=@"text/html";
        } else payload=okB ? JSON(@[@{@"translations":@[@{@"text":@"译文"}],@"detectedLanguage":@{@"language":@"en"}}]) : JSON(@[@{@"statusCode":@400}]);
        NSHTTPURLResponse *r=[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":ctype}];
        [self.client URLProtocol:self didReceiveResponse:r cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        [self.client URLProtocol:self didLoadData:payload]; [self.client URLProtocolDidFinishLoading:self]; return;
    }
    NSUInteger i=[allHosts indexOfObject:self.request.URL.host];
    BOOL ok=i!=NSNotFound && (NSInteger)i==successIndex;
    id body=nil;
    if (ok) body=@{@"responseStatus":@200,@"quotaFinished":@NO,@"responseData":@{@"translatedText":@"译文"}};
    else body=@{@"error":@"offline failure",@"responseStatus":@429};
    NSHTTPURLResponse *r=[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:ok?200:429 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":@"application/json"}];
    [self.client URLProtocol:self didReceiveResponse:r cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:JSON(body)]; [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end
@interface JBSSpyTranslator : JBSTranslator @end
@implementation JBSSpyTranslator
- (NSURLSessionConfiguration *)sessionConfiguration { NSURLSessionConfiguration *c=NSURLSessionConfiguration.ephemeralSessionConfiguration; c.protocolClasses=@[JBSOfflineProtocol.class]; return c; }
@end
static NSArray *Trace(void) { @synchronized(JBSOfflineProtocol.class) { return [trace copy]; } }
static void Reset(void) { @synchronized(JBSOfflineProtocol.class) { trace=[NSMutableArray new]; held=nil; } stalled=NO; successIndex=-1; bingSuccess=NO; }
static void Pump(void) { NSDate *until=[NSDate dateWithTimeIntervalSinceNow:.05]; while(until.timeIntervalSinceNow>0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.002]]; }
static void Wait(BOOL (^p)(void)) { NSDate *end=[NSDate dateWithTimeIntervalSinceNow:5]; while(!p() && end.timeIntervalSinceNow>0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.002]]; CHECK(p()); }
/// Bit 0 = MyMemory, bit 1 = Bing; both are key-less.
static void Mask(NSUInteger mask) { for(NSUInteger i=0;i<2;i++) CHECK(JBSSettingsSetTranslationProviderEnabled(1UL<<i,(mask&(1UL<<i))!=0)); }
static BOOL Cancelled(NSError *e) { return [e.domain isEqualToString:NSURLErrorDomain] && e.code==NSURLErrorCancelled; }
int main(void) { @autoreleasepool {
    allHosts=@[@"api.mymemory.translated.net"];
    NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"jbs-%@.plist",NSUUID.UUID.UUIDString]];
    setenv("JBS_SETTINGS_TEST_PATH",path.UTF8String,1); JBSSettingsReload();
    // Both free providers are on before any setting is written.
    CHECK((JBSSettingsTranslationProviders() & JBSTranslationProviderBing)!=0);
    CHECK((JBSSettingsTranslationProviders() & JBSTranslationProviderMyMemory)!=0);
    CHECK(!JBSChunks(@"")); CHECK(!JBSChunks([@"a" stringByPaddingToLength:10001 withString:@"a" startingAtIndex:0]));
    for(NSUInteger n=1;n<=100;n++) { NSString *unit=@"Hello 中文 👨‍👩‍👧‍👦 é\n"; NSMutableString *s=[NSMutableString new]; for(NSUInteger j=0;j<n;j++) [s appendString:unit]; NSArray *chunks=JBSChunks(s); CHECK(chunks.count>0); CHECK([[chunks componentsJoinedByString:@""] isEqualToString:s]); for(NSString *c in chunks) CHECK([c lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=450); }
    NSError *e=nil;
    CHECK([JBSParseResponse(JSON(@{@"responseStatus":@200,@"quotaFinished":@NO,@"responseData":@{@"translatedText":@"你好 &amp; 世界"}}),200,&e) isEqualToString:@"你好 & 世界"]);
    CHECK(!JBSParseResponse(JSON(@{@"responseStatus":@200,@"quotaFinished":@YES,@"responseData":@{@"translatedText":@"WARNING"}}),200,&e));
    CHECK(!JBSParseResponse(JSON(@{@"responseStatus":@200,@"responseData":@{@"translatedText":@"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS"}}),200,&e));
    CHECK(!JBSParseResponse(JSON(@{@"responseStatus":@429}),429,&e));
    NSString *bingHTML=@"<script>IG:\"129659C8E61D4EBC9142AC270302DC1F\";var params_AbusePreventionHelper = [1797754680492,\"FI_AMbFTQam639sWpb4RgBbJpEJYyjFX\",3600000];</script>";
    NSString *ig=nil,*bk=nil,*bt=nil;
    CHECK(JBSParseBingPage(bingHTML,&ig,&bk,&bt));
    CHECK([ig isEqualToString:@"129659C8E61D4EBC9142AC270302DC1F"]);
    CHECK([bk isEqualToString:@"1797754680492"]);
    CHECK([bt isEqualToString:@"FI_AMbFTQam639sWpb4RgBbJpEJYyjFX"]);
    CHECK(!JBSParseBingPage(@"<html><body>no token</body></html>",&ig,&bk,&bt));
    CHECK(!JBSParseBingPage(nil,&ig,&bk,&bt));
    CHECK([JBSParseBingResponse(JSON(@[@{@"translations":@[@{@"text":@"你好 &amp; 世界"}]}]),200,&e) isEqualToString:@"你好 & 世界"]);
    CHECK(!JBSParseBingResponse(JSON(@[@{@"statusCode":@205}]),200,&e) && e.code==205);
    CHECK(!JBSParseBingResponse(JSON(@[@{@"statusCode":@400}]),200,&e));
    CHECK(!JBSParseBingResponse(JSON(@{}),200,&e));
    // Every combination of the two free switches: the trace must follow the
    // fixed Bing -> MyMemory order and never invent a provider.
    NSArray *expectedBing=@[JBSBingHost,JBSBingHost];
    for(NSUInteger mask=0;mask<4;mask++) {
        Mask(mask); CHECK(JBSSettingsSetEnabled(YES)); Reset();
        JBSSpyTranslator *t=[JBSSpyTranslator new]; __block NSUInteger done=0;
        [t translateText:@"all fail" completion:^(NSString *text,NSError *error){ CHECK(!text && error); done++; }];
        Wait(^BOOL{return done==1;}); Pump(); CHECK(done==1);
        NSMutableArray *expected=[NSMutableArray new];
        if (mask & 2) [expected addObjectsFromArray:expectedBing];
        if (mask & 1) [expected addObject:@"api.mymemory.translated.net"];
        if (![Trace() isEqualToArray:expected]) fprintf(stderr,"mask=%lu trace=%s expected=%s\n",(unsigned long)mask,[[Trace() description] UTF8String],[[expected description] UTF8String]);
        CHECK([Trace() isEqualToArray:expected]);
    }
    // Bing: one page fetch for the token, then the translation POST.
    Mask(2); CHECK(JBSSettingsSetEnabled(YES)); Reset(); bingSuccess=YES;
    { JBSSpyTranslator *t=[JBSSpyTranslator new]; __block NSUInteger done=0;
      [t translateText:@"hello" completion:^(NSString *text,NSError *error){ CHECK(text && !error); CHECK([text isEqualToString:@"译文"]); done++; }];
      Wait(^BOOL{return done==1;}); Pump();
      NSArray *hops=Trace(); CHECK(hops.count==2); CHECK([hops[0] isEqualToString:JBSBingHost] && [hops[1] isEqualToString:JBSBingHost]); }
    // Free fallback: Bing unreachable, MyMemory answers; the second run of the
    // same text is served from cache instead of asking MyMemory again.
    Mask(3); Reset(); successIndex=0;
    { JBSSpyTranslator *t=[JBSSpyTranslator new]; __block NSUInteger done=0;
      [t translateText:@"fallback" completion:^(NSString *text,NSError *error){ CHECK(!error && [text isEqualToString:@"译文"]); done++; }];
      Wait(^BOOL{return done==1;});
      CHECK([Trace() isEqualToArray:(@[JBSBingHost,JBSBingHost,@"api.mymemory.translated.net"])]);
      NSUInteger count=Trace().count; done=0;
      [t translateText:@"fallback" completion:^(NSString *text,NSError *error){ CHECK(!error && [text isEqualToString:@"译文"]); done++; }];
      // The token is still cached, so only Bing's POST runs again; MyMemory's
      // chunk comes straight from the in-memory cache.
      Wait(^BOOL{return done==1;}); CHECK(Trace().count==count+1); }
    // A settings change invalidates an in-flight reader; cancelling does too.
    for(NSUInteger mode=0;mode<2;mode++) {
        Mask(1); CHECK(JBSSettingsSetEnabled(YES)); Reset(); stalled=YES;
        JBSSpyTranslator *t=[JBSSpyTranslator new]; __block NSUInteger done=0;
        [t translateText:@"policy race" completion:^(NSString *text,NSError *error){ CHECK(!text && Cancelled(error)); done++; }];
        Wait(^BOOL{return Trace().count==1;}); JBSOfflineProtocol *pending=nil; @synchronized(JBSOfflineProtocol.class) { pending=held; }
        CHECK(pending!=nil); NSString *token=[JBSSettingsDisableToken() copy];
        if(mode==0) [t cancel];
        else { CHECK(JBSSettingsSetTranslationProviderEnabled(JBSTranslationProviderMyMemory,NO)); CHECK(![token isEqualToString:JBSSettingsDisableToken()]); }
        stalled=NO; [pending deliver]; Wait(^BOOL{return done==1;}); Pump(); CHECK(done==1); CHECK(Trace().count==1);
    }
    // Redirect policy: same-host https only.
    Mask(1); Reset(); stalled=YES;
    JBSSpyTranslator *t=[JBSSpyTranslator new]; __block NSUInteger done=0;
    [t translateText:@"redirect" completion:^(NSString *text,NSError *error){ CHECK(!text && Cancelled(error)); done++; }];
    Wait(^BOOL{return Trace().count==1;});
    NSURLSession *session=[t valueForKey:@"session"]; NSURLSessionTask *task=[t valueForKey:@"task"];
    for(NSString *url in @[@"https://api.mymemory.translated.net/same",@"https://evil.example/blocked",@"http://api.mymemory.translated.net/plain",@"https://api.mymemory.translated.net:444/wrong",@"https://user:password@api.mymemory.translated.net/credentials"]) {
        __block BOOL called=NO,allowed=NO; NSURLRequest *r=[NSURLRequest requestWithURL:[NSURL URLWithString:url]];
        [t URLSession:session task:task willPerformHTTPRedirection:nil newRequest:r completionHandler:^(NSURLRequest *value){ called=YES; allowed=value!=nil; }];
        CHECK(called); CHECK(allowed==[url hasSuffix:@"/same"]);
    }
    CHECK(JBSSettingsSetTranslationProviderEnabled(JBSTranslationProviderMyMemory,NO));
    __block BOOL redirectDenied=NO;
    [t URLSession:session task:task willPerformHTTPRedirection:nil newRequest:task.originalRequest completionHandler:^(NSURLRequest *value){ redirectDenied=value==nil; }];
    CHECK(redirectDenied); Wait(^BOOL{return done==1;});
    // Consent for one mask cannot be stretched by switching on another provider.
    Mask(1); NSString *boundToken=[JBSSettingsDisableToken() copy]; Mask(3); Reset(); done=0;
    [t translateText:@"consent" authorizedProviders:1 controlToken:boundToken completion:^(NSString *text,NSError *error){ CHECK(!text && Cancelled(error)); done++; }];
    Wait(^BOOL{return done==1;}); CHECK(Trace().count==0);
    CHECK(JBSSettingsSetEnabled(NO)); Reset(); done=0;
    [t translateText:@"disabled" completion:^(NSString *text,NSError *error){ CHECK(!text && Cancelled(error)); done++; }];
    Wait(^BOOL{return done==1;}); CHECK(Trace().count==0);
    // Both switches off is a clear message, not a silent failure.
    CHECK(JBSSettingsSetEnabled(YES)); Mask(0); Reset(); done=0;
    [t translateText:@"nothing on" completion:^(NSString *text,NSError *error){ CHECK(!text && error); done++; }];
    Wait(^BOOL{return done==1;}); CHECK(Trace().count==0);
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    printf("{\"foundation_checks\":%lu,\"provider_masks\":4,\"network\":\"offline all HTTP(S) intercepted\",\"redirect_delegate_tested\":true,\"device_tested\":false,\"success\":true}\n",(unsigned long)checks);
} return 0; }
