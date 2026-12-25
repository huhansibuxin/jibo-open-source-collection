#ifndef JBS_CLIP_STORE_H
#define JBS_CLIP_STORE_H

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface JBSClipEntry : NSObject
@property(nonatomic) int64_t entryId;
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *preview;
@property(nonatomic) int64_t createdAt;      /* Unix 秒 */
@property(nonatomic) BOOL pinned;
@property(nonatomic) NSInteger kind;         /* 0 普通文本, 1 URL */
@property(nonatomic, copy, nullable) NSString *sourceBundle;  /* 记录来源应用 */
@end

/* 剪贴板历史。设计要点：
 *  - 只能靠轮询 UIPasteboard.changeCount。跨进程 pasteboard 的 XPC 是私有的，
 *    hook 它会在系统更新后立刻失效，而 changeCount 是公开且稳定的。
 *  - 轮询只读 changeCount（不读内容），这不会触发"允许粘贴"提示。
 *    只有 changeCount 变了才读一次 items，那一次才可能触发提示 ——
 *    这是系统强制的，绕不过，但可以把频率降到"每次复制只问一次"。
 *  - 存储用 SQLite，放在 /var/mobile/Library/JiboQuick/clip.db。
 */
@interface JBSClipStore : NSObject
+ (instancetype)shared;

/* 开始/停止轮询。启动时调一次即可。 */
- (void)startMonitoring;
- (void)stopMonitoring;

/* 立刻同步一次（用户手动点"刷新"）。 */
- (void)syncNow;

/* 最近 N 条，按时间倒序（「全部」列表，不含已从全部移出的收藏）。 */
- (NSArray<JBSClipEntry *> *)recentEntries:(NSInteger)limit;
/* 收藏列表（pinned=1），独立于「全部」的移出操作。 */
- (NSArray<JBSClipEntry *> *)pinnedEntries:(NSInteger)limit;

/* 手动写入一条（从历史面板里"再复制一次"不应该产生新条目）。 */
- (void)touchEntry:(JBSClipEntry *)entry;

/* 从「全部」移出（只隐藏，收藏里仍保留）。 */
- (BOOL)hideEntry:(int64_t)entryId;
/* 真删数据库行。 */
- (BOOL)deleteEntry:(int64_t)entryId;
/* 固定/取消固定。固定项不参与淘汰。 */
- (BOOL)setPinned:(BOOL)pinned entryId:(int64_t)entryId;
- (void)clearAll;

/* 统计，用于设置页显示。 */
- (NSInteger)count;
- (unsigned long long)totalBytes;

/* 当前 changeCount，调试用。 */
- (NSInteger)lastChangeCount;
/* 最近一次采集是否"拿到了 changeCount 却取不到文本"。
 * 面板空态据此提示用户去开公开读取兜底，免得只能靠翻日志判断。 */
- (BOOL)lastCaptureFailed;
@end

NS_ASSUME_NONNULL_END
#endif /* JBS_CLIP_STORE_H */