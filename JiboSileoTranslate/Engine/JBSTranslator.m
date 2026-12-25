#import "JBSTranslator.h"
#import "../Sources/JBSSettings.h"
#import <stdlib.h>

static NSError *JBSError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"com.jiboteng.sileotranslate" code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}
/// RFC 3986 form encoding: everything except unreserved characters is escaped,
/// so "&", "=", "+" and newlines inside the text cannot break the body.
static NSString *JBSFormEncode(NSString *value) {
    if (![value isKindOfClass:NSString.class]) return @"";
    NSMutableCharacterSet *allowed=[NSMutableCharacterSet alphanumericCharacterSet];
    [allowed addCharactersInString:@"-._~"];
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}
NSArray<NSString *> *JBSChunks(NSString *text) {
    if (![text isKindOfClass:NSString.class] || !text.length) return nil;
    NSData *data=[text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:NO];
    if (!data || data.length>10000) return nil;
    NSMutableArray *out=[NSMutableArray array]; NSUInteger start=0,end=0,bytes=0;
    while (end<text.length) {
        NSRange range=[text rangeOfComposedCharacterSequenceAtIndex:end];
        NSUInteger size=[[text substringWithRange:range] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if (size>450) return nil;
        if (bytes+size>450) { [out addObject:[text substringWithRange:NSMakeRange(start,end-start)]]; start=end; bytes=0; }
        end=NSMaxRange(range); bytes+=size;
        if (bytes>=320 && [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:[text characterAtIndex:range.location]]) { [out addObject:[text substringWithRange:NSMakeRange(start,end-start)]]; start=end; bytes=0; }
    }
    if (end>start) [out addObject:[text substringFromIndex:start]];
    return out;
}
static NSString *JBSDecode(NSString *text) {
    for (NSArray *pair in @[@[@"&quot;", @"\""], @[@"&#39;", @"'"], @[@"&lt;", @"<"], @[@"&gt;", @">"], @[@"&amp;", @"&"]]) text=[text stringByReplacingOccurrencesOfString:pair[0] withString:pair[1]];
    return text;
}
NSString *JBSParseResponse(NSData *data, NSInteger status, NSError **error) {
    NSString *message=status==429 ? @"MyMemory 免费额度已用尽（按 IP 每日限额，次日恢复）。" : @"MyMemory 暂时无法翻译，请稍后重试。";
    if (status==200 && data.length && data.length<=262144) {
        id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([json isKindOfClass:NSDictionary.class]) {
            id quota=json[@"quotaFinished"];
            id body=json[@"responseData"];
            id text=[body isKindOfClass:NSDictionary.class] ? body[@"translatedText"] : nil;
            if ((!quota || [quota isKindOfClass:NSNull.class] || ![quota boolValue]) && [text isKindOfClass:NSString.class]) {
                NSString *value=JBSDecode(text);
                // A quota warning is not a translation.
                if (value.length && value.length<=16000 && [value rangeOfString:@"MYMEMORY WARNING"].location==NSNotFound) return value;
            }
            if ([quota respondsToSelector:@selector(boolValue)] && [quota boolValue]) message=@"MyMemory 免费额度已用尽（按 IP 每日限额，次日恢复）。";
        }
    }
    if (error) *error=JBSError(status,message); return nil;
}
static NSString *const JBSBingBrowserUA=@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.5 Mobile/15E148 Safari/604.1";
static NSString *JBSBingMatch(NSString *text, NSString *pattern, NSUInteger group) {
    if (!text.length || !pattern.length) return nil;
    NSRegularExpression *regex=[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    NSTextCheckingResult *match=[regex firstMatchInString:text options:0 range:NSMakeRange(0,text.length)];
    if (!match || match.numberOfRanges<=group) return nil;
    NSRange range=[match rangeAtIndex:group];
    if (range.location==NSNotFound) return nil;
    return [text substringWithRange:range];
}
BOOL JBSParseBingPage(NSString *html, NSString **ig, NSString **key, NSString **token) {
    if (ig) *ig=nil; if (key) *key=nil; if (token) *token=nil;
    if (![html isKindOfClass:NSString.class] || !html.length) return NO;
    NSString *igValue=JBSBingMatch(html,@"IG:\"([0-9A-Fa-f]{16,64})\"",1);
    NSString *rawKey=JBSBingMatch(html,@"params_AbusePreventionHelper\\s*=\\s*\\[([0-9]{10,16}),\"([^\"]{4,128})\"",1);
    NSString *rawToken=JBSBingMatch(html,@"params_AbusePreventionHelper\\s*=\\s*\\[([0-9]{10,16}),\"([^\"]{4,128})\"",2);
    BOOL ok=igValue.length && rawKey.length && rawToken.length;
    if (ig) *ig=igValue; if (key) *key=rawKey; if (token) *token=rawToken;
    return ok;
}
NSString *JBSParseBingResponse(NSData *data, NSInteger status, NSError **error) {
    NSString *message=status==429 ? @"必应翻译请求过于频繁，请稍后重试。" : @"必应翻译暂时不可用，请稍后重试。";
    if (status==200 && data.length && data.length<=262144) {
        id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([json isKindOfClass:NSArray.class] && [json count] && [json[0] isKindOfClass:NSDictionary.class]) {
            NSDictionary *first=json[0];
            id code=first[@"statusCode"];
            if (code && ![code isKindOfClass:NSNull.class]) {
                NSInteger value=[code respondsToSelector:@selector(integerValue)] ? [code integerValue] : 0;
                // 205 = the page token expired; the caller refetches once.
                message=value==205 ? @"必应翻译令牌已失效。" : [NSString stringWithFormat:@"必应翻译接口错误（%@）",[code description]];
                if (error) *error=JBSError(value,message); return nil;
            }
            id rows=first[@"translations"];
            if ([rows isKindOfClass:NSArray.class] && [rows count] && [rows[0] isKindOfClass:NSDictionary.class]) {
                NSString *text=[rows[0][@"text"] isKindOfClass:NSString.class] ? JBSDecode(rows[0][@"text"]) : nil;
                if (text.length && text.length<=16000) return text;
            }
        }
        message=@"必应翻译返回了空译文";
    }
    if (error) *error=JBSError(status,message); return nil;
}
static NSString *JBSProviderName(JBSTranslationProviderMask provider) {
    switch (provider) {
        case JBSTranslationProviderMyMemory: return @"MyMemory";
        case JBSTranslationProviderBing: return @"必应翻译";
        default: return @"翻译服务";
    }
}
/// Per-provider byte budget for one request: even a free channel should not be
/// asked 25 times for one page, because that is what trips rate limits.
static NSUInteger JBSProviderByteLimit(JBSTranslationProviderMask provider) {
    switch (provider) {
        case JBSTranslationProviderMyMemory: return 450;   // hard 500-byte cap
        default: return 900;                               // Bing ~1000 chars
    }
}
/// Slice one chunk at a composed-character boundary, preferring a whitespace
/// break once 3/4 of the budget is used so a sentence is not cut mid-word.
static NSString *JBSChunkAt(NSString *text, NSUInteger offset, NSUInteger limit, NSUInteger *next) {
    if (![text isKindOfClass:NSString.class] || offset>=text.length || limit<1) return nil;
    NSUInteger i=offset, bytes=0;
    while (i<text.length) {
        NSRange range=[text rangeOfComposedCharacterSequenceAtIndex:i];
        NSString *unit=[text substringWithRange:range];
        NSUInteger size=[unit lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if (size>limit) return nil;
        if (bytes+size>limit) break;
        i=NSMaxRange(range); bytes+=size;
        if (bytes>=limit*3/4 && [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[text characterAtIndex:range.location]]) break;
    }
    if (i<=offset) return nil;
    if (next) *next=i;
    return [text substringWithRange:NSMakeRange(offset,i-offset)];
}
@interface JBSTranslator () <NSURLSessionTaskDelegate>
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) NSURLSessionDataTask *task;
@property(nonatomic,strong) NSCache<NSString *,NSString *> *cache;
@property(nonatomic,copy) void (^completion)(NSString *,NSError *);
@property(nonatomic,copy) NSString *source;
@property(nonatomic) NSUInteger offset;
@property(nonatomic,strong) NSMutableArray<NSString *> *results;
@property(nonatomic,copy) NSArray<NSNumber *> *providers;
@property(nonatomic,strong) NSError *lastError;
@property(nonatomic) JBSTranslationProviderMask failedProviders;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) NSUInteger providerIndex;
/// Bing's free endpoint is a two-step dance: spend one GET to pick up a
/// short-lived key/token pair, then POST the text with it. Cached for 30 min.
@property(nonatomic,copy) NSString *bingKey;
@property(nonatomic,copy) NSString *bingToken;
@property(nonatomic,copy) NSString *bingIG;
@property(nonatomic) NSTimeInterval bingTokenTime;
@property(nonatomic) BOOL bingRetried;
@property(nonatomic) BOOL requestRetried;
@property(nonatomic) JBSTranslationProviderMask policyProviders;
@property(nonatomic,copy) NSString *policyToken;
@end
@implementation JBSTranslator
// Re-read durable policy at every asynchronous boundary; do not depend on
// Darwin delivery order or a provider array captured before Settings changed.
- (BOOL)policyStillValid {
    JBSSettingsReload();
    return JBSSettingsEnabled() && self.policyProviders==JBSSettingsTranslationProviders() && [self.policyToken isEqualToString:JBSSettingsDisableToken()];
}
- (instancetype)init { if ((self=[super init])) { _cache=[NSCache new]; _cache.countLimit=128; _cache.totalCostLimit=524288; } return self; }
- (void)finish:(NSString *)text error:(NSError *)error {
    NSAssert(NSThread.isMainThread,@"main queue required"); void (^done)(NSString *,NSError *)=self.completion; self.completion=nil;
    self.task=nil; [self.session invalidateAndCancel]; self.session=nil; self.source=nil; self.results=nil; self.providers=nil; self.lastError=nil; self.failedProviders=0;
    if (done) dispatch_async(dispatch_get_main_queue(),^{ done(text,error); });
}
- (void)cancel { if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(),^{ [self cancel]; }); return; } self.generation++; [self finish:nil error:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]]; }
- (NSURLSessionConfiguration *)sessionConfiguration { return NSURLSessionConfiguration.ephemeralSessionConfiguration; }
/// Fixed, documented fallback order: Bing's free endpoint first (reachable from
/// mainland China without a key), then MyMemory as the quota-limited last resort.
- (NSArray<NSNumber *> *)enabledProviders {
    JBSTranslationProviderMask mask=JBSSettingsTranslationProviders() & ~self.failedProviders;
    NSArray *all=@[@(JBSTranslationProviderBing),@(JBSTranslationProviderMyMemory)];
    NSMutableArray *out=[NSMutableArray array]; for (NSNumber *item in all) if (mask & item.unsignedIntegerValue) [out addObject:item]; return out;
}
- (BOOL)bingTokenFresh {
    return self.bingKey.length && self.bingToken.length && self.bingIG.length && (NSDate.date.timeIntervalSince1970-self.bingTokenTime)<1800;
}
- (void)fetchBingToken {
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://cn.bing.com/translator"]];
    [request setValue:JBSBingBrowserUA forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"text/html,application/xhtml+xml" forHTTPHeaderField:@"Accept"];
    request.timeoutInterval=20;
    NSUInteger generation=self.generation; __weak typeof(self) weakSelf=self;
    self.task=[self.session dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error) {
        dispatch_async(dispatch_get_main_queue(),^{
            JBSTranslator *s=weakSelf; if (!s || !s.completion || generation!=s.generation) return; if (![s policyStillValid]) { [s cancel]; return; }
            s.task=nil;
            NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
            NSString *html=(!error && status==200 && data.length && data.length<=2097152) ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
            NSString *ig=nil,*key=nil,*token=nil;
            if (html.length) JBSParseBingPage(html,&ig,&key,&token);
            if (!ig.length || !key.length || !token.length) {
                s.failedProviders|=JBSTranslationProviderBing;
                s.lastError=error ? JBSError(error.code,[NSString stringWithFormat:@"必应翻译：获取页面令牌失败（%@），请检查网络后重试。",error.localizedDescription]) : JBSError(status,@"必应翻译：页面里没有找到访问令牌，可能被网络拦截或页面改版。");
                s.providerIndex++; [s nextRequest]; return;
            }
            s.bingIG=ig; s.bingKey=key; s.bingToken=token; s.bingTokenTime=NSDate.date.timeIntervalSince1970; s.bingRetried=NO;
            [s nextRequest];
        });
    }];
    [self.task resume];
}
- (NSMutableURLRequest *)bingRequestForChunk:(NSString *)chunk error:(NSError **)error {
    if (![self bingTokenFresh]) { if (error) *error=JBSError(7,@"必应翻译令牌尚未就绪。"); return nil; }
    NSString *url=[NSString stringWithFormat:@"https://cn.bing.com/ttranslatev3?isVertical=1&IG=%@&IID=translator.5029.1",JBSFormEncode(self.bingIG)];
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    request.HTTPMethod=@"POST"; request.timeoutInterval=20;
    NSMutableArray *fields=[NSMutableArray array];
    for (NSArray *pair in @[@[@"fromLang",@"auto-detect"],@[@"to",@"zh-Hans"],@[@"text",chunk],@[@"token",self.bingToken],@[@"key",self.bingKey]])
        [fields addObject:[NSString stringWithFormat:@"%@=%@",pair[0],JBSFormEncode(pair[1])]];
    request.HTTPBody=[[fields componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [request setValue:JBSBingBrowserUA forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://cn.bing.com/translator" forHTTPHeaderField:@"Referer"];
    return request;
}
- (NSURLRequest *)requestForProvider:(JBSTranslationProviderMask)provider chunk:(NSString *)chunk error:(NSError **)error {
    NSMutableURLRequest *request=nil;
    if (provider==JBSTranslationProviderMyMemory) {
        NSURLComponents *components=[NSURLComponents componentsWithString:@"https://api.mymemory.translated.net/get"];
        components.queryItems=@[[NSURLQueryItem queryItemWithName:@"q" value:chunk],[NSURLQueryItem queryItemWithName:@"langpair" value:@"en|zh-CN"]];
        request=[NSMutableURLRequest requestWithURL:components.URL];
    } else {
        request=[self bingRequestForChunk:chunk error:error];
        if (!request) return nil;
    }
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    return request;
}
- (NSString *)cacheKey:(JBSTranslationProviderMask)provider chunk:(NSString *)chunk { return [NSString stringWithFormat:@"%lu|%@",(unsigned long)provider,chunk]; }
- (void)nextRequest {
    if (!self.completion) return;
    if (![self policyStillValid]) { [self cancel]; return; }
    if (self.offset>=self.source.length) { [self finish:[self.results componentsJoinedByString:@""] error:nil]; return; }
    while (self.providerIndex<self.providers.count && (self.failedProviders & self.providers[self.providerIndex].unsignedIntegerValue)) self.providerIndex++;
    if (self.providerIndex>=self.providers.count) {
        NSError *error=self.lastError ?: JBSError(-2,@"没有可用的翻译服务。");
        if (self.providers.count>1 && self.lastError) error=JBSError(error.code,[NSString stringWithFormat:@"已尝试 %lu 个免费翻译服务，仍未成功。最后原因：%@\n\n点“重试”可再试一次；如持续失败，多半是公共接口被限流，过一会儿再翻。",(unsigned long)self.providers.count,error.localizedDescription]);
        [self finish:nil error:error]; return;
    }
    JBSTranslationProviderMask provider=self.providers[self.providerIndex].unsignedIntegerValue;
    NSUInteger nextOffset=self.offset;
    NSString *chunk=JBSChunkAt(self.source,self.offset,JBSProviderByteLimit(provider),&nextOffset);
    if (!chunk.length) { self.failedProviders|=provider; self.lastError=JBSError(8,@"正文分段失败，请翻译较短的详情页。"); self.providerIndex++; [self nextRequest]; return; }
    // Punctuation-only runs cost a request and come back unchanged: keep them.
    NSCharacterSet *letters=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"];
    if ([chunk rangeOfCharacterFromSet:letters].location==NSNotFound) { [self.results addObject:chunk]; self.offset=nextOffset; self.providerIndex=0; [self nextRequest]; return; }
    NSString *cached=[self.cache objectForKey:[self cacheKey:provider chunk:chunk]];
    if (cached) { [self.results addObject:cached]; self.offset=nextOffset; self.providerIndex=0; self.lastError=nil; [self nextRequest]; return; }
    if (provider==JBSTranslationProviderBing && ![self bingTokenFresh]) { [self fetchBingToken]; return; }
    NSError *buildError=nil; NSURLRequest *request=[self requestForProvider:provider chunk:chunk error:&buildError];
    if (!request) { self.failedProviders|=provider; self.lastError=buildError; self.providerIndex++; [self nextRequest]; return; }
    NSUInteger generation=self.generation, providerIndex=self.providerIndex; __weak typeof(self) weakSelf=self;
    self.task=[self.session dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error) {
        dispatch_async(dispatch_get_main_queue(),^{ JBSTranslator *s=weakSelf; if (!s || !s.completion || generation!=s.generation || providerIndex!=s.providerIndex) return; if (![s policyStillValid]) { [s cancel]; return; } s.task=nil; NSString *translated=nil; NSError *parseError=nil;
            if (!error) { NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0; translated=provider==JBSTranslationProviderMyMemory ? JBSParseResponse(data,status,&parseError) : JBSParseBingResponse(data,status,&parseError); }
            if (!translated && provider==JBSTranslationProviderBing && parseError.code==205 && !s.bingRetried) {
                // The page token expired mid-page: drop it and refetch once.
                s.bingRetried=YES; s.bingKey=nil; s.bingToken=nil; s.bingIG=nil; s.bingTokenTime=0;
                [s nextRequest]; return;
            }
            // One transparent retry on a dropped connection: free endpoints are
            // flaky over mobile data, and the text is cheap to resend.
            if (!translated && error && !s.requestRetried) { s.requestRetried=YES; [s nextRequest]; return; }
            if (!translated) { s.requestRetried=NO; s.failedProviders|=provider; s.lastError=error ? JBSError(error.code,[NSString stringWithFormat:@"%@：网络请求失败（%@），请检查网络后重试。",JBSProviderName(provider),error.localizedDescription]) : parseError; s.providerIndex++; [s nextRequest]; return; }
            s.requestRetried=NO;
            NSCharacterSet *ws=NSCharacterSet.whitespaceAndNewlineCharacterSet; NSUInteger left=0,right=chunk.length; while (left<right && [ws characterIsMember:[chunk characterAtIndex:left]]) left++; while (right>left && [ws characterIsMember:[chunk characterAtIndex:right-1]]) right--; translated=[NSString stringWithFormat:@"%@%@%@",[chunk substringToIndex:left],[translated stringByTrimmingCharactersInSet:ws],[chunk substringFromIndex:right]];
            [s.cache setObject:translated forKey:[s cacheKey:provider chunk:chunk] cost:[translated lengthOfBytesUsingEncoding:NSUTF8StringEncoding]]; [s.results addObject:translated]; s.offset=nextOffset; s.providerIndex=0; s.lastError=nil; [s nextRequest];
        });
    }]; [self.task resume];
}
- (void)translateText:(NSString *)text completion:(void (^)(NSString *,NSError *))completion {
    if (!NSThread.isMainThread) { NSString *copy=[text copy]; dispatch_async(dispatch_get_main_queue(),^{ [self translateText:copy completion:completion]; }); return; }
    JBSSettingsReload();
    [self translateText:text authorizedProviders:JBSSettingsTranslationProviders() controlToken:JBSSettingsDisableToken() completion:completion];
}
- (void)translateText:(NSString *)text authorizedProviders:(NSUInteger)providers controlToken:(NSString *)token completion:(void (^)(NSString *,NSError *))completion {
    if (!NSThread.isMainThread) { NSString *copy=[text copy], *boundToken=[token copy]; dispatch_async(dispatch_get_main_queue(),^{ [self translateText:copy authorizedProviders:providers controlToken:boundToken completion:completion]; }); return; }
    [self cancel]; JBSSettingsReload(); self.completion=[completion copy]; self.policyProviders=providers; self.policyToken=[token copy]; NSArray<NSString *> *parts=JBSChunks(text); self.providers=[self enabledProviders];
    if (![self policyStillValid]) { [self cancel]; return; }
    if (!parts.count) { [self finish:nil error:JBSError(1,@"未找到可翻译文字，或正文超过 10000 字节。请翻译较短的详情页。")]; return; }
    self.source=[text copy]; self.offset=0;
    if (!self.providers.count) { [self finish:nil error:JBSError(2,@"翻译服务都已关闭，请在设置里至少打开「必应翻译」或「MyMemory」。")]; return; }
    NSURLSessionConfiguration *config=[self sessionConfiguration]; config.HTTPCookieStorage=nil; config.HTTPCookieAcceptPolicy=NSHTTPCookieAcceptPolicyNever; config.HTTPShouldSetCookies=NO; config.URLCache=nil; config.requestCachePolicy=NSURLRequestReloadIgnoringLocalCacheData; config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=60;
    self.session=[NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:NSOperationQueue.mainQueue]; self.results=[NSMutableArray array]; self.providerIndex=0; self.lastError=nil; self.failedProviders=0; self.requestRetried=NO; [self nextRequest];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    (void)response;
    BOOL current=session==self.session && task==self.task && self.completion!=nil;
    BOOL policy=current && [self policyStillValid];
    NSURL *origin=task.originalRequest.URL, *target=request.URL;
    BOOL allowed=policy && [origin.scheme.lowercaseString isEqualToString:@"https"] && [target.scheme.lowercaseString isEqualToString:@"https"] && [target.host.lowercaseString isEqualToString:origin.host.lowercaseString] && (!target.port || target.port.integerValue==443) && !target.user.length && !target.password.length;
    completionHandler(allowed ? request : nil);
    if (current && !policy) [self cancel];
}
@end
