#ifndef JB_ICON_CORE_H
#define JB_ICON_CORE_H
#include <stddef.h>
typedef struct { char op; double p[6]; } JBPathStep;
typedef struct { double scale, x, y, fillWidth; int valid; } JBIconGeometry;
extern const JBPathStep JBIconSteps[];
extern const size_t JBIconStepCount;
/* Unit silhouette is 34 x 20. Invalid readings keep the native icon visible. */
JBIconGeometry JBIconCalculate(double width, double height, double level);
/* 0 = 骨形, 1 = 胶囊, 2 = 圆角方, 3 = 心形, 4 = 糖果. All share the 34 x 20 canvas. */
const JBPathStep *JBIconShapeSteps(int shape, size_t *count);
JBIconGeometry JBIconCalculateShape(double width, double height, double level, int shape);
double JBIconTextCenterX(int shape);
double JBIconTextCenterY(int shape);
#define JB_SHAPE_BONE 0
#define JB_SHAPE_PILL 1
#define JB_SHAPE_SQUIRCLE 2
#define JB_SHAPE_HEART 3
#define JB_SHAPE_CANDY 4
/* 1.0.26 枪械系：多子路径的形状，数字坐在机匣里，纵向空间很窄 */
#define JB_SHAPE_AK 5
#define JB_SHAPE_M4 6
#define JB_SHAPE_M200 7
#define JB_SHAPE_PISTOL 8
#define JB_SHAPE_SHOVEL 9
/* 1.0.31 东风系列：纯弹体剪影，横向朝右，仍是 34x20 画布 */
#define JB_SHAPE_DF5B 10
#define JB_SHAPE_DF41 11
#define JB_SHAPE_DF17 12
#define JB_SHAPE_DF26 13
#define JB_SHAPE_DF100 14
/* 1.0.31 战机系列：俯视剪影，机头朝右 */
#define JB_SHAPE_J20 15
#define JB_SHAPE_J16 16
#define JB_SHAPE_J10C 17
#define JB_SHAPE_J35 18
#define JB_SHAPE_J15 19
/* 1.0.31 海军系列：侧视剪影，舰艏朝右 */
#define JB_SHAPE_055 20
#define JB_SHAPE_FUJIAN 21
#define JB_SHAPE_LHD075 22
#define JB_SHAPE_SUB094 23
#define JB_SHAPE_TYPE022 24

/* 1.0.30 可爱五款（笑脸表情，双拼空槽 + 五官叠加层） */
#define JB_SHAPE_CUTE_SMILE 25
#define JB_SHAPE_CUTE_WINK 26
#define JB_SHAPE_CUTE_HEART 27
#define JB_SHAPE_CUTE_COOL 28
#define JB_SHAPE_CUTE_SLEEPY 29
/* 1.0.30 外卖车五款（九号为电自造型） */
#define JB_SHAPE_BLACKKNIGHT 30
#define JB_SHAPE_JIUHAO 31
#define JB_SHAPE_NIU 32
#define JB_SHAPE_ZEEHO 33
#define JB_SHAPE_BIKE 34
#define JB_SHAPE_MAX JB_SHAPE_BIKE
/* 形状卡分组数（每组五块）：几何 / 可爱 / 穿越火线 / 东风 / 战机 / 海军 / 外卖车 */
#define JB_SHAPE_GROUPS 7

/* 1 = 枪械形状（字号、可用宽度、充电位置都要另算） */
int JBIconShapeIsGun(int shape);
/* 可爱表情形状：返回五官叠加路径（眼睛/嘴），非可爱形状返回 NULL */
const JBPathStep *JBIconShapeFillSteps(int shape, size_t *count);
const JBPathStep *JBIconShapeFaceSteps(int shape, size_t *count);
/* 1 = 可爱表情形状（双拼空槽、不显示数字、不显示闪电） */
int JBIconShapeIsCute(int shape);
/* 1 = 墨镜款：五官固定深色，不随状态栏反色 */
int JBIconShapeFaceFixedDark(int shape);
/* 枪械形状专属配色；返回 0 表示该形状没有签名色，走设置里的填充颜色 */
int JBIconShapeRGB(int shape, double *red, double *green, double *blue);
/* 字号上限相对 JBFontCap 的比例（枪械机匣矮，需要缩到一半左右） */
double JBIconTextCapScale(int shape);
/* 数字可用的最大宽度（图标单位），charging 时给闪电让位 */
double JBIconTextAvailUnits(int shape, int charging);
/* Neutral native foreground: 1 = dark outline, 0 = light, -1 = unusable. */
int JBIconOutlineForRGB(double red, double green, double blue, double alpha);
/* -1 means unknown; never substitute a fabricated percentage. */
int JBIconPercent(double level);
/* Charging pulse runs only while displayed charge is below 100%. */
int JBIconShouldPulse(double level,int charging);
typedef struct {
 double x,y,size,labelX,labelY,labelWidth,labelHeight,fontSize; int valid;
} JBPopupGeometry;
JBPopupGeometry JBPopupCalculate(double screenWidth,double screenHeight);
#endif
