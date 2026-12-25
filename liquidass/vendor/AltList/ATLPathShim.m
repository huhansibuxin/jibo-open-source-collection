#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>

// 内嵌 AltList 时需要的最小实现（原定义位于 AltList.x，含 Logos 钩子，故单独抽出）
NSString *safe_getExecutablePath(void)
{
	char executablePathC[PATH_MAX];
	uint32_t executablePathCSize = sizeof(executablePathC);
	_NSGetExecutablePath(&executablePathC[0], &executablePathCSize);
	return [NSString stringWithUTF8String:executablePathC];
}
