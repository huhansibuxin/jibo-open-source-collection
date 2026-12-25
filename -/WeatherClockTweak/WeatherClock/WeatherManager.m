#import "WeatherManager.h"
#import "WeatherClockPrefs.h"
#import <math.h>

/// 天气结果缓存有效期（秒）
static const NSTimeInterval WCCacheTTL = 600;

@interface WeatherManager ()
@property (nonatomic, copy)   WCWeatherCompletion pending;
@property (nonatomic, strong, nullable) WCCurrentCondition *cached;
@property (nonatomic, copy)   NSString *cachedCity;
@property (nonatomic, assign) NSTimeInterval cachedAt;
@end

@implementation WCDayForecast
@end

@implementation WCCurrentCondition
@end

@implementation WeatherManager

+ (instancetype)shared {
    static WeatherManager *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

#pragma mark - 对外入口

- (void)requestLocationAndWeather:(WCWeatherCompletion)completion {
    self.pending = completion;

    NSString *city = [[WCPPrefs stringForKey:kWCWeatherCity default:@""]
                      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    // 缓存有效期内、且对应同一城市才复用；改城市后丢弃旧缓存重新请求
    BOOL cacheHit = self.cached
        && ([[NSDate date] timeIntervalSince1970] - self.cachedAt) < WCCacheTTL
        && [self.cachedCity isEqualToString:city];
    if (cacheHit) {
        [self finish:self.cached error:nil];
        return;
    }

    if (city.length == 0) {
        [self finish:[self placeholderWithCity:@""] error:nil];
        return;
    }

    [self fetchCityCodes:city completion:^(NSArray<NSString *> *codes) {
        if (codes.count == 0) {
            [self finish:[self placeholderWithCity:city] error:nil];
            return;
        }
        [self fetchWeatherCodes:codes city:city];
    }];
}

#pragma mark - 城市名 → 天气网城市码候选

/// 去掉行政区划后缀（区/县/市/旗/盟/地区…），保留“州”等地名
- (NSString *)stripAdminSuffix:(NSString *)name {
    NSArray *suffixes = @[@"自治区", @"地区", @"盟", @"区", @"县", @"市", @"旗"];
    for (NSString *suf in suffixes) {
        if (name.length > suf.length && [name hasSuffix:suf]) {
            return [name substringToIndex:name.length - suf.length];
        }
    }
    return name;
}

/// 把 toy1 候选码展开：街道/区县码长度大于 9 时，额外取前 9 位地级市码
- (NSArray<NSString *> *)expandCandidates:(NSArray<NSString *> *)codes {
    NSMutableOrderedSet<NSString *> *set = [NSMutableOrderedSet orderedSet];
    for (NSString *code in codes) {
        if (![code isKindOfClass:[NSString class]] || code.length == 0) continue;
        [set addObject:code];
        if (code.length > 9) [set addObject:[code substringToIndex:9]];
    }
    return [set array];
}

/// 先按原名搜；为空再按去后缀名搜，返回去重保序的城市码列表
- (void)fetchCityCodes:(NSString *)city completion:(void (^)(NSArray<NSString *> *codes))done {
    [self queryToy1:city completion:^(NSArray<NSString *> *codes) {
        if (codes.count) { done(codes); return; }
        NSString *stripped = [self stripAdminSuffix:city];
        if (stripped.length && ![stripped isEqualToString:city]) {
            [self queryToy1:stripped completion:done];
        } else {
            done(@[]);
        }
    }];
}

/// 直接请求 toy1 城市搜索，解析 ref 首段城市码
- (void)queryToy1:(NSString *)name completion:(void (^)(NSArray<NSString *> *codes))done {
    NSString *enc = [name stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://toy1.weather.com.cn/search?cityname=%@", enc]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"https://www.weather.com.cn/" forHTTPHeaderField:@"Referer"];
    req.timeoutInterval = 12;

    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSArray<NSString *> *codes = @[];
        @try {
            if (data) {
                NSString *jsonp = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (jsonp.length) {
                    NSMutableString *s = [jsonp mutableCopy];
                    [s replaceOccurrencesOfString:@"(" withString:@"" options:0 range:NSMakeRange(0, s.length)];
                    [s replaceOccurrencesOfString:@")" withString:@"" options:0 range:NSMakeRange(0, s.length)];
                    NSArray *arr = [NSJSONSerialization JSONObjectWithData:[s dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                    if ([arr isKindOfClass:[NSArray class]] && arr.count) {
                        NSMutableOrderedSet<NSString *> *set = [NSMutableOrderedSet orderedSet];
                        for (id item in arr) {
                            if (![item isKindOfClass:[NSDictionary class]]) continue;
                            NSString *ref = item[@"ref"];
                            if ([ref isKindOfClass:[NSString class]] && ref.length) {
                                NSString *code = [ref componentsSeparatedByString:@"~"].firstObject;
                                if (code.length) [set addObject:code];
                            }
                        }
                        codes = [set array];
                    }
                }
            }
        } @catch (NSException *e) { }
        dispatch_async(dispatch_get_main_queue(), ^{ done(codes); });
    }];
    [t resume];
}

#pragma mark - 城市码 → 天气（逐个候选尝试）

- (void)fetchWeatherCodes:(NSArray<NSString *> *)codes city:(NSString *)city {
    NSMutableArray<NSString *> *mut = [NSMutableArray arrayWithArray:[self expandCandidates:codes]];
    [self tryNextCode:mut city:city];
}

- (void)tryNextCode:(NSMutableArray<NSString *> *)codes city:(NSString *)city {
    NSString *code = codes.firstObject;
    if (!code) {
        [self finish:[self placeholderWithCity:city] error:nil];
        return;
    }
    [codes removeObjectAtIndex:0];

    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"http://t.weather.itboy.net/api/weather/city/%@", code]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 12;

    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        BOOL ok = NO;
        WCCurrentCondition *cond = nil;
        @try {
            if (data) {
                NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([json[@"status"] integerValue] == 200 && [json[@"data"] isKindOfClass:[NSDictionary class]]) {
                    cond = [self parseWeather:json city:city];
                    ok = (cond.forecasts.count > 0);
                }
            }
        } @catch (NSException *e) { }

        if (ok && cond) {
            self.cached = cond;
            self.cachedCity = city;
            self.cachedAt = [[NSDate date] timeIntervalSince1970];
            dispatch_async(dispatch_get_main_queue(), ^{ [self finish:cond error:nil]; });
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{ [self tryNextCode:codes city:city]; });
        }
    }];
    [t resume];
}

/// 解析 itboy 响应为天气条件；返回 nil 表示数据不完整
- (nullable WCCurrentCondition *)parseWeather:(NSDictionary *)json city:(NSString *)city {
    NSDictionary *d = json[@"data"];
    NSDictionary *cityInfo = json[@"cityInfo"];
    NSString *cityName = [cityInfo isKindOfClass:[NSDictionary class]] ? [cityInfo[@"city"] description] : nil;
    WCCurrentCondition *cond = [self placeholderWithCity:cityName.length ? cityName : city];
    if (![d isKindOfClass:[NSDictionary class]]) return nil;

    double nowTemp = [[self numberFromText:[d[@"wendu"] description]] doubleValue];
    NSInteger humidity = [self extractInt:[d[@"shidu"] description]];
    cond.tempC = (NSInteger)round(nowTemp);
    cond.aqiLevel = [d[@"quality"] description].length ? d[@"quality"] : @"--";

    NSArray *forecast = d[@"forecast"];
    if (!([forecast isKindOfClass:[NSArray class]] && forecast.count)) return nil;

    NSDictionary *today = forecast[0];
    cond.conditionText = [today[@"type"] description];
    cond.lowC  = [self extractInt:[today[@"low"] description]];
    cond.highC = [self extractInt:[today[@"high"] description]];
    NSInteger windLevel = [self extractInt:[today[@"fl"] description]];
    cond.windText = [NSString stringWithFormat:@"%@ %@",
                     [today[@"fx"] description], [today[@"fl"] description]];
    cond.aqi = [today[@"aqi"] integerValue];
    cond.feelsLikeC = [self feelsLikeWithTemp:nowTemp humidity:humidity windLevel:windLevel];

    NSMutableArray<WCDayForecast *> *days = [NSMutableArray array];
    for (NSInteger i = 0; i < forecast.count && days.count < 3; i++) {
        NSDictionary *f = forecast[i];
        WCDayForecast *day = [[WCDayForecast alloc] init];
        day.weekday = [f[@"week"] description];
        day.conditionText = [f[@"type"] description];
        day.iconName = [self iconNameForText:day.conditionText];
        day.lowC  = [self extractInt:[f[@"low"] description]];
        day.highC = [self extractInt:[f[@"high"] description]];
        [days addObject:day];
    }
    cond.forecasts = days;
    cond.dressTip = [self dressTipForLow:cond.lowC condition:cond.conditionText];
    return cond;
}

#pragma mark - 占位

- (WCCurrentCondition *)placeholderWithCity:(NSString *)city {
    WCCurrentCondition *c = [[WCCurrentCondition alloc] init];
    c.locationName = city ?: @"";
    c.conditionText = @"--";
    c.tempC = 0;
    c.feelsLikeC = 0;
    c.lowC = 0;
    c.highC = 0;
    c.aqi = 0;
    c.aqiLevel = @"--";
    c.windText = @"";
    c.dressTip = @"";
    c.forecasts = @[];
    return c;
}

#pragma mark - 解析与映射

/// 从中文+数字文本（如 "低温 -5℃"、"36%"）中提取第一个整数
- (NSInteger)extractInt:(NSString *)text {
    NSString *num = [self numberFromText:text];
    return num.length ? [num integerValue] : 0;
}

/// 提取文本中的数字（含负号），返回字符串；无数值返回 nil
- (NSString *)numberFromText:(NSString *)text {
    if (!text.length) return nil;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"-?\\d+(\\.\\d+)?" options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!m) return nil;
    return [text substringWithRange:m.range];
}

/// 体感温度（本地粗略估算：偏凉有风加风寒、偏暖高湿加闷热；分段修正避免与实际温度恒等）
- (NSInteger)feelsLikeWithTemp:(double)t humidity:(NSInteger)rh windLevel:(NSInteger)wl {
    double feel = t;
    // 风寒：气温偏凉时，风力越大体感越低；低于 10℃ 修正更明显
    if (t < 20) {
        double factor = t < 10 ? 1.6 : 0.8;
        feel -= wl * 1.0 * factor;
    }
    // 闷热：气温偏暖时，湿度越大体感越高；28℃ 以上修正更明显
    if (t >= 20) {
        double humidity = MAX(0, rh - 50);
        double factor = t >= 28 ? 1.4 : 0.8;
        feel += humidity / 10.0 * factor;
    }
    return (NSInteger)round(feel);
}

- (NSString *)iconNameForText:(NSString *)text {
    if ([text containsString:@"雪"])  return @"snow";
    if ([text containsString:@"雷"])  return @"thunder";
    if ([text containsString:@"雨"])  return @"rain";
    if ([text containsString:@"雾"])  return @"fog";
    if ([text containsString:@"阴"])  return @"cloudy";
    if ([text containsString:@"多云"]) return @"partlycloudy";
    return @"sunny";
}

/// 按今日最低温 + 天气现象生成本地穿衣提醒
- (NSString *)dressTipForLow:(NSInteger)low condition:(NSString *)cond {
    NSMutableArray *parts = [NSMutableArray array];
    NSString *main;
    if (low < 0)        main = @"羽绒服配保暖内衣，帽子围巾手套齐备";
    else if (low <= 4)  main = @"厚羽绒服或棉服，注意头颈保暖";
    else if (low <= 11) main = @"厚外套加毛衣/卫衣";
    else if (low <= 19) main = @"长袖外搭薄外套";
    else if (low <= 27) main = @"薄长袖或短袖，早晚添件外衣";
    else                main = @"短袖短裤，注意防晒补水";
    [parts addObject:main];

    if ([cond containsString:@"雨"]) [parts addObject:@"出门带伞"];
    if ([cond containsString:@"雪"]) [parts addObject:@"路滑慢行注意防滑"];
    // 防晒仅在天气较暖和时提示；晴冷天/冬天穿厚外套时不再提示防晒
    if ([cond containsString:@"晴"] && low >= 12) [parts addObject:@"注意防晒"];
    return [parts componentsJoinedByString:@"，"];
}

#pragma mark - 收尾

- (void)finish:(WCCurrentCondition *)cond error:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.pending) self.pending(cond, error);
    });
}

@end
