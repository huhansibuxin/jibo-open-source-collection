#import "JMModel.h"

@implementation JMProcInfo
- (uint64_t)netTotal { return _netWifiIn + _netWifiOut + _netWwanIn + _netWwanOut; }
@end

@implementation JMAppInfo
- (uint64_t)totalSize { return _bundleSize + _dataSize; }
- (uint64_t)netTotal { return _netWifiIn + _netWifiOut + _netWwanIn + _netWwanOut; }
@end

@implementation JMTweakInfo
@end
@implementation JMBatteryInfo
@end
@implementation JMMemInfo
@end
@implementation JMDiskInfo
@end
@implementation JMNetInfo
@end

@implementation JMSystemInfo
- (instancetype)init {
    if ((self = [super init])) {
        _battery = [JMBatteryInfo new];
        _mem = [JMMemInfo new];
        _disk = [JMDiskInfo new];
        _net = [JMNetInfo new];
    }
    return self;
}
@end