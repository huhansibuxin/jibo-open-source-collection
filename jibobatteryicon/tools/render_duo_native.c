/*
 * render_duo_native.c —— Duo 三合一绘制层的 macOS 原生渲染自检器
 *
 * 用途：Linux 本地没有 CoreGraphics/CoreText，无法运行 JBDuoDraw.c。
 * 在 GitHub Actions 的 macos-15-intel runner 上用 Xcode clang 编译本文件 +
 * src/JBDuoDraw.c，把 16 个关键状态渲染成 540x540 大图（270pt@2x，1 设计单位=1px）
 * 以及若干 44pt@3x 真机尺寸小图，上传 artifact，出包前肉眼核对：
 *   - C 版几何是否与 duo_enhance_preview.py 一致（环/WiFi/水滴/4 点）；
 *   - 环顶数字 / 环内数字 / 充电闪电 / 状态配色 / 无 WiFi 制式是否正确；
 *   - 44pt 真机小尺寸下数字与细节是否仍可辨认。
 *
 * 编译（macOS）：
 *   clang -O2 -Isrc tools/render_duo_native.c src/JBDuoDraw.c \
 *     -framework CoreGraphics -framework CoreText -framework CoreFoundation \
 *     -framework ImageIO -o /tmp/render_duo
 * 运行：
 *   /tmp/render_duo /tmp/duorender
 *
 * 说明：本文件只在 CI 自检使用，不参与 deb 打包（build_fat.py 只编 src 目录下的 .c）。
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <sys/stat.h>
#include <sys/types.h>

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>

#include "JBDuoDraw.h"

static void write_png(CGImageRef img, const char *path) {
    if (!img || !path) return;
    CFStringRef pathStr = CFStringCreateWithCString(NULL, path, kCFStringEncodingUTF8);
    if (!pathStr) return;
    CFURLRef url = CFURLCreateWithFileSystemPath(NULL, pathStr, kCFURLPOSIXPathStyle, false);
    if (url) {
        CGImageDestinationRef dest =
            CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL);
        if (dest) {
            CGImageDestinationAddImage(dest, img, NULL);
            CGImageDestinationFinalize(dest);
            CFRelease(dest);
        }
        CFRelease(url);
    }
    CFRelease(pathStr);
}

/* 带背景色渲染（模拟浅灰 / 深黑状态栏底），返回 CGImage（调用方 release）。 */
static CGImageRef render_bg(const JBDuoState *st, const JBDuoPrefs *pf,
                            double wPt, double hPt, double scale,
                            double br, double bg, double bb) {
    size_t wPx = (size_t)ceil(wPt * scale);
    size_t hPx = (size_t)ceil(hPt * scale);
    if (wPx < 2 || hPx < 2) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, wPx, hPx, 8, 0, cs,
                                           kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;

    /* 先在像素坐标铺背景（此时尚未 scale） */
    CGContextSetRGBFillColor(ctx, br, bg, bb, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, (CGFloat)wPx, (CGFloat)hPx));

    CGContextScaleCTM(ctx, scale, scale);
    JBDuoDraw(ctx, CGRectMake(0, 0, wPt, hPt), st, pf);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

typedef struct {
    const char *file;
    int dark, pct, charging, lowPower;
    int wifiOn, wifiBars, cellBars;
    const char *net;
    int numPos, bolt, stateColor, netType, expanded;
    double bg[3];
    int cellBars2;   /* 1.0.43 副卡格数：>0 时底部画 8 点（双卡），0 画原装 4 点 */
} DuoCase;

int main(int argc, char **argv) {
    const char *outdir = (argc > 1 && argv[1] && *argv[1]) ? argv[1] : "/tmp/duorender";

    if (mkdir(outdir, 0755) != 0 && errno != EEXIST) {
        fprintf(stderr, "mkdir failed: %s (errno=%d)\n", outdir, errno);
        return 1;
    }

    const double LIGHT[3] = { 236.0/255.0, 236.0/255.0, 236.0/255.0 };
    const double DARK[3]  = { 28.0/255.0, 28.0/255.0, 30.0/255.0 };

    /* 24 态：16 个基础态 + 8 个 1.0.43 双卡/环电量边界态。
     * 数组大小留空由初始化器推断，循环用 sizeof 取长度，避免增删用例后硬编码失配。 */
    const DuoCase cases[] = {
        /* 01 原装极简满电 */
        { "duo_01_original", 0,100,0,0, 1,3,4, "", 0,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 02 深底白图标 */
        { "duo_02_dark",     1, 82,0,0, 1,3,4, "", 0,0,0,0,0, {DARK[0],DARK[1],DARK[2]}, 0 },
        /* 03 64% 环填充 */
        { "duo_03_64",       0, 64,0,0, 1,3,4, "", 0,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 04 低电 12% 红 */
        { "duo_04_lowred",   0, 12,0,0, 1,2,3, "", 0,0,1,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 05 环顶数字 71 */
        { "duo_05_ring71",   0, 71,0,0, 1,3,4, "", 1,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 06 环内数字 64 */
        { "duo_06_center64", 0, 64,0,0, 1,3,4, "", 2,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 07 环顶 + 充电绿闪电 */
        { "duo_07_ringbolt", 0, 71,1,0, 1,3,4, "", 1,1,1,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 08 环内 + 充电闪电 */
        { "duo_08_centerbolt",0,80,1,0, 1,3,4, "", 2,1,1,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 09 充电绿环 + 闪电（无数字） */
        { "duo_09_charge",   0, 80,1,0, 1,3,4, "", 0,1,1,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 10 省电黄 + 24 */
        { "duo_10_lowpower", 0, 24,0,1, 1,2,4, "", 1,0,1,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 11 危险红 + 12 */
        { "duo_11_danger",   0, 12,0,0, 1,1,2, "", 1,0,1,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 12 无 WiFi 环内 5G */
        { "duo_12_5g",       0, 79,0,0, 0,0,4, "5G", 2,0,0,1,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 13 无 WiFi 环内 4G */
        { "duo_13_4g",       0, 55,0,0, 0,0,3, "4G", 2,0,0,1,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 14 展开态（expanded 强制详细布局，numPos 留 OFF 验证强制生效） */
        { "duo_14_expand",   0, 64,0,0, 1,3,4, "", 0,0,0,0,1, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 15 深底环顶数字 */
        { "duo_15_darkring", 1, 71,0,0, 1,3,4, "", 1,0,0,0,0, {DARK[0],DARK[1],DARK[2]}, 0 },
        /* 16 环内数字 + 状态配色（充电绿环但无闪电，验证配色与数字共存） */
        { "duo_16_centercolor",0,64,1,0, 1,3,4, "", 2,0,1,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* ===== 1.0.43：环电量缺口映射修复 + 双卡 8 点 ===== */
        /* 17 RING 40% 单卡 WiFi（复现真机截图电量，验证缺口不吞进度） */
        { "duo_17_ring40_single", 0, 40,0,0, 1,3,4, "", 1,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 0 },
        /* 18 RING 40% 双卡8点 + 无WiFi中心5G（对标竞品 IMG_2761，最关键） */
        { "duo_18_ring40_dual5g", 0, 40,0,0, 0,0,4, "5G", 1,0,0,1,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 4 },
        /* 19 RING 50% 双卡8点（左段刚好填满到缺口左沿，临界） */
        { "duo_19_ring50_dual", 0, 50,0,0, 1,3,4, "", 1,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 4 },
        /* 20 RING 60% 双卡8点（左段满后跨缺口填右段） */
        { "duo_20_ring60_dual", 0, 60,0,0, 1,3,4, "", 1,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 4 },
        /* 21 RING 100% 双卡8点（两段全满） */
        { "duo_21_ring100_dual", 0,100,0,0, 1,3,4, "", 1,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 4 },
        /* 22 RING 40% 双卡8点 + WiFi满格（中心 WiFi 弧，不显示制式） */
        { "duo_22_ring40_dualwifi", 0,40,0,0, 1,3,4, "", 1,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 4 },
        /* 23 OFF 无数字 双卡8点（原装 C 环 + 底部 8 点） */
        { "duo_23_off_dual", 0, 64,0,0, 1,3,4, "", 0,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 4 },
        /* 24 CENTER 环内数字64 双卡8点 */
        { "duo_24_center64_dual", 0,64,0,0, 1,3,4, "", 2,0,0,0,0, {LIGHT[0],LIGHT[1],LIGHT[2]}, 4 },
    };

    int ok = 0, fail = 0;
    int caseCount = (int)(sizeof(cases) / sizeof(cases[0]));
    for (int i = 0; i < caseCount; i++) {
        const DuoCase *cs = &cases[i];
        JBDuoState st;
        memset(&st, 0, sizeof(st));
        st.valid = 1;
        st.dark = cs->dark;
        st.batteryPct = cs->pct;
        st.charging = cs->charging;
        st.lowPower = cs->lowPower;
        st.wifiOn = cs->wifiOn;
        st.wifiBars = cs->wifiBars;
        st.cellBars = cs->cellBars;
        st.cellTotal = 4;
        st.cellBars2 = cs->cellBars2;
        if (cs->net && *cs->net) strncpy(st.netType, cs->net, sizeof(st.netType) - 1);

        JBDuoPrefs pf = JBDuoDefaultPrefs();
        pf.numPos = cs->numPos;
        pf.bolt = cs->bolt;
        pf.stateColor = cs->stateColor;
        pf.netType = cs->netType;
        pf.expanded = cs->expanded;

        /* 大图：270pt @2x = 540px，1 设计单位 = 1px，与 Python 540 裁剪图同尺寸 */
        CGImageRef img = render_bg(&st, &pf, 270.0, 270.0, 2.0,
                                   cs->bg[0], cs->bg[1], cs->bg[2]);
        if (!img) { fprintf(stderr, "render fail %s\n", cs->file); fail++; continue; }
        char path[640];
        snprintf(path, sizeof(path), "%s/%s.png", outdir, cs->file);
        write_png(img, path);
        CGImageRelease(img);
        ok++;

        /* 真机小图：44pt @3x = 132px，关键状态（05/06/07/12/15 + 双卡对标 18/22） */
        if (i == 4 || i == 5 || i == 6 || i == 11 || i == 14 || i == 17 || i == 21) {
            CGImageRef sm = render_bg(&st, &pf, 44.0, 44.0, 3.0,
                                      cs->bg[0], cs->bg[1], cs->bg[2]);
            if (sm) {
                char spath[640];
                snprintf(spath, sizeof(spath), "%s/small_%s.png", outdir, cs->file);
                write_png(sm, spath);
                CGImageRelease(sm);
            }
        }
    }

    printf("duo native render done: ok=%d fail=%d dir=%s\n", ok, fail, outdir);
    return fail ? 2 : 0;
}
