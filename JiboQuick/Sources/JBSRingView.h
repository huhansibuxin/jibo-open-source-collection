#ifndef JBS_RING_VIEW_H
#define JBS_RING_VIEW_H

#import <UIKit/UIKit.h>
#import "JBSActions.h"

NS_ASSUME_NONNULL_BEGIN

/* 环上的一个动作。icon 用 SF Symbol 名 + 回落文字（老系统符号可能缺）。 */
@interface JBSQuickAction : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy, nullable) NSString *symbol;
@property(nonatomic, copy, nullable) NSString *fallback;  /* 符号缺失时显示的字 */
// 支持的 URL scheme 列表（按顺序尝试）。为空表示用 handler。
@property(nonatomic, copy, nullable) NSArray<NSString *> *urlSchemes;
// 长按副动作的 URL 列表（点=主，长按=副）。空的表示这行没有长按副动作。
@property(nonatomic, copy, nullable) NSArray<NSString *> *altSchemes;
// 直接可执行（非 URL 动作，比如"剪贴板历史""截屏"）。
@property(nonatomic, copy, nullable) void (^handler)(void);
@property(nonatomic) BOOL requiresAppInstalled;  /* 装了才显示 */
+ (instancetype)actionWithIdentifier:(NSString *)ident
                               title:(NSString *)title
                              symbol:(nullable NSString *)symbol;
@end

/* 环形快捷菜单。生命周期：
 *   JBSRingView *ring = [[JBSRingView alloc] initWithHostView:...];
 *   [ring revealWithProgress:]  —— 手势拖动时逐帧
 *   [ring trackFinger:]         —— 手指移动时高亮
 *   [ring commit] / [ring cancel]
 * 全部方法都必须在主线程调用；内部不做任何 dispatch。
 */
@interface JBSRingView : UIView

- (instancetype)initWithFrame:(CGRect)frame NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/* anchor：手柄在屏幕边缘的锚点（环心）。edgeRight：手柄贴哪边。
 * safeInsets 由调用方传入 window.safeAreaInsets。 */
- (instancetype)initWithAnchor:(CGPoint)anchor
                     edgeRight:(BOOL)edgeRight
                    safeInsets:(UIEdgeInsets)safeInsets
                         items:(NSArray<JBSQuickAction *> *)items NS_DESIGNATED_INITIALIZER;

/* 0→1 展开；内部走 ease 曲线，并把条目从环心弹到落点。 */
- (void)revealWithProgress:(CGFloat)progress;
/* 手指位置（窗口坐标系）。更新高亮，返回当前高亮索引（-1 表示无）。 */
- (NSInteger)trackFinger:(CGPoint)finger;
- (NSInteger)highlightedIndex;
/* 提交当前高亮项。返回被执行的动作，nil 表示没选中。 */
- (nullable JBSQuickAction *)commit;
/* 收起并移除。completion 里做清理。 */
- (void)dismissWithSelection:(BOOL)selection completion:(nullable void (^)(void))completion;
/* 屏幕尺寸/安全区变化后重排（旋转、分屏、横竖屏）。 */
- (void)relayoutWithAnchor:(CGPoint)anchor
                 edgeRight:(BOOL)edgeRight
                safeInsets:(UIEdgeInsets)safeInsets;
/* 手指是否还在环的命中范围内（超出则视为取消）。 */
- (BOOL)containsFinger:(CGPoint)finger;

/* ---- 第二种交互：轻点短柄展开后，直接点条目 ----
 * 拖出式（trackFinger/commit）和点按式（本例）共用同一套落点与动画，
 * 但只有点按式需要真正的触摸命中，所以单独开关。 */
@property(nonatomic) BOOL tapSelectEnabled;
@property(nonatomic, copy, nullable) void (^onItemSelected)(JBSQuickAction *action);
/* 点空白处 = 取消。 */
@property(nonatomic, copy, nullable) void (^onCancel)(void);
/* 长按某一行 = 这一行的副动作。 */
@property(nonatomic, copy, nullable) void (^onItemLongPressed)(JBSQuickAction *action);
/* 按系统当前状态刷新各行的"开着"标记（手电/静音/录屏）。 */
- (void)refreshActiveStates;
/* 点按式下，返回 point 落在哪个条目视图上（nil 表示空白）。 */
- (nullable UIView *)itemViewAtPoint:(CGPoint)point;
/* 点按式下把某条目标记为高亮（不触发提交）。 */
- (void)setHighlightedIndex:(NSInteger)index;

@end

NS_ASSUME_NONNULL_END

#endif /* JBS_RING_VIEW_H */