/* JLSConfig.h — 全局可调参数（改这里就够，不用动算法） */
#ifndef JLS_CONFIG_H
#define JLS_CONFIG_H

/* ---- 倒计时 ---- */
#define JLS_COUNTDOWN_SECONDS      2.0    /* 面板上显示的读秒（用户要求 2 秒） */
#define JLS_COUNTDOWN_TICK         0.1    /* 读秒刷新间隔 */

/* ---- 录制 ---- */
#define JLS_MAX_RECORD_SECONDS     120.0  /* 硬上限，防止忘停 */
#define JLS_MIN_RECORD_SECONDS     0.2    /* 技术下限：会话刚起就停会拿到空缓冲 */
#define JLS_MIN_RESULT_ROWS        32     /* 结果有效性：至少拼进这么多行才算长截图
                                           * 用"内容增量"而不是"时长"判定 —— 用户可能
                                           * 录了 3 秒但只滑了 2px，时长判据会放过废图 */

/* ---- 静止判定（"检测到屏幕暂停后两秒自动停止"） ---- */
#define JLS_STILL_THRESHOLD        2.2    /* 平均像素差 < 这个值 → 认为画面没动（0~255） */
#define JLS_STILL_SECONDS          2.0    /* 连续静止多久触发停止 */
#define JLS_STILL_GRACE_SECONDS    0.4    /* 开录后至少这段时间不做静止判定 */
#define JLS_TICK                   0.05   /* 主循环节拍 */

/* ---- 位移估计 ---- */
#define JLS_TRACK_ROW_STEP         1      /* 纵向不降采样：位移直接等于源图像素 */
#define JLS_TRACK_COL_STEP         2      /* 横向每 4 列取 1 列（位移只看纵向，抽样无损） */
#define JLS_MIN_OVERLAP_RATIO      0.08   /* 至少要有 8% 重叠才敢拼 */
#define JLS_MAX_SHIFT_RATIO        0.45
/* 单帧位移超过帧高这个比例，视为"甩太快/丢帧太多"：重叠区不够，
 * 位移估计一旦偏 1~2 行就会在那一段留下错位或重影，所以对这种帧
 * 把代价门限收紧（见 JLStitch.c），不合格就丢掉等下一帧 */
#define JLS_BIG_SHIFT_RATIO        0.25   /* 单帧最多前进 45%：0.85 时一甩就把整屏重复拼进去 */
#define JLS_ACCEPT_COST            9.0    /* 最佳位移的平均像素差 < 9 → 接受这一帧 */
#define JLS_COARSE_STEP            1      /* 粗搜步长：用行剖面逐行扫，不漏小位移 */
#define JLS_FINE_RADIUS            6      /* 精搜半径（二维代价） */
#define JLS_TIE_TOLERANCE          1.6    /* 代价接近时优先取更小位移 */
#define JLS_AMBIGUITY_ABS          0.35   /* 周期歧义：代价绝对差下限（噪声波动量级） */
#define JLS_AMBIGUITY_REL          0.08   /* 周期歧义：相对最优代价的比例裕度 */


/* ---- 输出 ---- */
#define JLS_JPEG_QUALITY           0.94
#define JLS_MAX_CANVAS_ROWS        16000  /* 画布行数上限：720 宽 RGBA 约 46MB，40k 会吃掉 115MB */

#endif