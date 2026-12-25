/*
 * render_cellular_native.c —— 蜂窝 25 款 C 绘制的 macOS 原生渲染自检器
 *
 * 用途：Linux 本地没有 CoreGraphics/CoreText，无法运行 JBCellularDraw.c。
 * 在 GitHub Actions 的 macos-latest runner 上用 Xcode clang 编译本文件 +
 * src/JBCellularDraw.c，把 25 款 × {5G,4G,LTE} 渲染成 PNG 上传 artifact，
 * 出包前肉眼核对“是否还有两个 5G 重影 / 描边渐变是否与设计稿一致”。
 *
 * 编译（macOS）：
 *   clang -O2 -Isrc tools/render_cellular_native.c src/JBCellularDraw.c \
 *     -framework CoreGraphics -framework CoreText -framework CoreFoundation \
 *     -framework ImageIO -o /tmp/render_cell
 * 运行：
 *   /tmp/render_cell /tmp/cellrender
 *
 * 说明：本文件只在 CI 自检使用，不参与 deb 打包（build_fat.py 只编 src/*.c）。
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>

#include "JBCellularDraw.h"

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

int main(int argc, char **argv) {
    const char *outdir = (argc > 1 && argv[1] && *argv[1]) ? argv[1] : "/tmp/cellrender";

    char mkdirCmd[600];
    snprintf(mkdirCmd, sizeof(mkdirCmd), "mkdir -p '%s'", outdir);
    if (system(mkdirCmd) != 0) {
        fprintf(stderr, "mkdir failed: %s\n", outdir);
        return 1;
    }

    /* 每款渲染 5G / 4G / LTE 三种制式，便于核对文字跟随与三字符缩字。 */
    static const char *texts[3] = {"5G", "4G", "LTE"};
    int ok = 0, fail = 0;

    for (int s = 0; s < JB_CELLULAR_STYLE_COUNT; s++) {
        for (int t = 0; t < 3; t++) {
            /* 240x128 pt @2x = 480x256 px，正好是 120x64 设计盒的 2 倍等比。 */
            CGImageRef img = JBCellularCreateImage(s, texts[t], 240.0, 128.0, 2.0);
            if (!img) {
                fprintf(stderr, "render fail style=%d text=%s\n", s, texts[t]);
                fail++;
                continue;
            }
            char path[640];
            snprintf(path, sizeof(path), "%s/s%02d_%s.png", outdir, s, texts[t]);
            write_png(img, path);
            CGImageRelease(img);
            ok++;
        }
    }

    printf("cellular native render done: ok=%d fail=%d dir=%s\n", ok, fail, outdir);
    return fail ? 2 : 0;
}
