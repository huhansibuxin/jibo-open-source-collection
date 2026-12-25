#!/bin/bash
# 季伯全家桶 —— 五合一总包
# 用法: bash pack.sh rootless|roothide
#
# 做法：直接复用五个模块已经出好、真机跑过的 deb（dylib 与设置包二进制一律不重编译，
#      避免架构/ABI 风险），只做重组：
#        1. 各自原来的「设置入口 plist」全部删掉 —— 设置里不再出现 5 个图标
#        2. 五个模块的 dylib / 资源原样保留
#        3. 放入季伯全家桶的设置包和唯一入口 plist
#        4. control 里声明 Conflicts / Replaces 五个旧包，apt 会自动先卸载它们
set -e

SCHEME=${1:-rootless}
ROOT=$(cd "$(dirname "$0")" && pwd)
CH=/home/user/Doubao/chats
VER=1.0.0
NAME=季伯全家桶

if [ "$SCHEME" = "roothide" ]; then
  SUFFIX=隐根; ARCH=iphoneos-arm64e; PREFIX=""
else
  SUFFIX=无根; ARCH=iphoneos-arm64; PREFIX="var/jb/"
fi

BAT="$CH/38458233331562498/交付/季伯电池图标-1.1.1-测试-$SUFFIX.deb"
LIQ="$CH/38458264160731650/季伯液态-2.0-测试-$SUFFIX.deb"
CLK="$CH/38456310483232514/WeatherClock安装包/时间卡片-2.4.6-测试-$SUFFIX.deb"
MAR="$CH/38458417480638210/BorderMarqueeTweak/packages/季伯灯-0.4.27-测试-$SUFFIX.deb"
ISL="$CH/38458031831579138/JiBoDao/季伯岛-1.0.43-$SUFFIX.deb"

for f in "$BAT" "$LIQ" "$CLK" "$MAR" "$ISL"; do
  [ -f "$f" ] || { echo "缺少源包: $f"; exit 1; }
done
[ -f "$ROOT/build/JiBoFamilyPrefs" ] || { echo "先跑 build.sh"; exit 1; }

WORK=$ROOT/build/pack-$SCHEME
rm -rf "$WORK"
mkdir -p "$WORK/root"

echo "==> 解包五个模块"
for f in "$BAT" "$LIQ" "$CLK" "$MAR" "$ISL"; do
  dpkg-deb -x "$f" "$WORK/root"
done

PLDIR="$WORK/root/${PREFIX}Library/PreferenceLoader/Preferences"
PBDIR="$WORK/root/${PREFIX}Library/PreferenceBundles"

echo "==> 摘掉五个旧入口（图标 + plist）"
rm -f "$PLDIR/JiboBatteryIcon.plist" "$PLDIR/JiboBatteryIcon.png" \
      "$PLDIR/JiboBatteryIcon@2x.png" "$PLDIR/JiboBatteryIcon@3x.png"
rm -f "$PLDIR/LiquidAssPrefs.plist"
rm -f "$PLDIR/WeatherClock.plist"
rm -f "$PLDIR/BorderMarquee.plist" "$PLDIR/Icon.png" "$PLDIR/Icon@2x.png" "$PLDIR/Icon@3x.png"
rm -f "$PLDIR/JiBoDao.plist"

echo "==> 放入季伯全家桶设置包"
FAM="$PBDIR/JiBoFamilyPrefs.bundle"
rm -rf "$FAM"
mkdir -p "$FAM"
cp "$ROOT/JiBoFamily/Info.plist" "$FAM/Info.plist"
cp "$ROOT/JiBoFamily/BatteryRoot.plist" "$FAM/BatteryRoot.plist"
cp "$ROOT/JiBoFamily/MarqueeRoot.plist" "$FAM/MarqueeRoot.plist"
cp "$ROOT/JiBoFamily/RowBattery.png" "$ROOT/JiBoFamily/RowLiquid.png" \
   "$ROOT/JiBoFamily/RowClock.png" "$ROOT/JiBoFamily/RowMarquee.png" \
   "$ROOT/JiBoFamily/RowIsland.png" "$FAM/"
cp "$ROOT/JiBoFamily/Icon.png" "$ROOT/JiBoFamily/Icon@2x.png" "$ROOT/JiBoFamily/Icon@3x.png" "$FAM/"
cp "$ROOT/build/JiBoFamilyPrefs" "$FAM/JiBoFamilyPrefs"
chmod 0755 "$FAM/JiBoFamilyPrefs"

echo "==> 唯一入口 plist"
mkdir -p "$PLDIR"
cp "$ROOT/layout/Library/PreferenceLoader/Preferences/JiBoFamily.plist" "$PLDIR/JiBoFamily.plist"
cp "$ROOT/JiBoFamily/Icon.png" "$PLDIR/Icon.png"
cp "$ROOT/JiBoFamily/Icon@2x.png" "$PLDIR/Icon@2x.png"
cp "$ROOT/JiBoFamily/Icon@3x.png" "$PLDIR/Icon@3x.png"

echo "==> control"
mkdir -p "$WORK/root/DEBIAN"
cat > "$WORK/root/DEBIAN/control" <<CTRL
Package: com.jiboteng.jibofamily
Name: $NAME
Version: $VER
Architecture: $ARCH
Section: Tweaks
Depends: mobilesubstrate, preferenceloader, firmware (>= 15.0), firmware (<< 17.3.2)
Conflicts: local.jibo.batteryicon, com.jiboteng.jiboyetai, com.jiboteng.weatherclock, com.doubao.weatherclock, com.jiboteng.bordermarquee, com.jiboteng.jibodao, com.ios27.animations
Replaces: local.jibo.batteryicon, com.jiboteng.jiboyetai, com.jiboteng.weatherclock, com.doubao.weatherclock, com.jiboteng.bordermarquee, com.jiboteng.jibodao, com.ios27.animations
Maintainer: 季伯腾
Author: 季伯腾
Icon: https://sini921.github.io/repo/sileodepiction/icon/weatherclock.png
SileoDepiction: https://sini921.github.io/repo/sileodepiction/weatherclock/js.json
Description: 五个插件合成一个包，设置里只留一个「季伯全家桶」图标，进去按模块分别打开各自设置页。
 .
 内含模块（与单独安装版功能完全一致，偏好域沿用，升级不丢配置）：
 1. 季伯电池 —— 状态栏电池改双圆头 + 绿色电量，长按弹出真实电量。
 2. 液态玻璃 —— iOS 27 风格液态玻璃 / 动画 / 键盘玻璃效果。
 3. 时间卡片 —— 点状态栏时间弹出时钟 / 天气 / 网速 / 电池卡片。
 4. 跑马灯 —— 屏幕内边缘 LED 跑马灯，13 种灯效，常亮 / 充电 / 通知触发。
 5. 灵动岛 —— 刘海屏补一个自绘胶囊岛，显示音乐与消息。
 .
 模块版本：电池 1.1.1 · 液态 2.0 · 时间卡片 2.4.6 · 季伯灯 0.4.27 · 季伯岛 1.0.43
 装此包前请先卸载上面五个单独安装包（已声明 Conflicts，apt 会自动处理）。
CTRL

echo "==> postinst"
cat > "$WORK/root/DEBIAN/postinst" <<'POST'
#!/bin/sh
killall -9 Preferences 2>/dev/null || true
# 找到注入文件所在目录（无根在 /var/jb 下，隐根在 / 下），再铺到各加载器会扫描的目录
SRC=
for C in /var/jb/Library/MobileSubstrate/DynamicLibraries /Library/MobileSubstrate/DynamicLibraries; do
  if [ -d "$C" ] && [ -f "$C/JiBoDao.dylib" ]; then SRC=$C; break; fi
done
if [ -n "$SRC" ]; then
  for D in /var/jb/Library/TweakInject /Library/TweakInject /var/jb/Library/MobileSubstrate/DynamicLibraries /Library/MobileSubstrate/DynamicLibraries; do
    [ -d "$D" ] || continue
    [ "$D" = "$SRC" ] && continue
    for F in JiboBatteryIcon JiboBatteryPrefsActions LiquidAssRWB liquidass LiquidAssBackboardd WeatherClock BorderMarquee BorderMarqueePrefsActions JiBoDao; do
      [ -f "$SRC/$F.dylib" ] || continue
      cp -f "$SRC/$F.dylib" "$D/$F.dylib" 2>/dev/null || true
      cp -f "$SRC/$F.plist" "$D/$F.plist" 2>/dev/null || true
      chown 0:0 "$D/$F.dylib" "$D/$F.plist" 2>/dev/null || true
      chmod 644 "$D/$F.dylib" "$D/$F.plist" 2>/dev/null || true
    done
  done
fi
exit 0
POST
chmod 0755 "$WORK/root/DEBIAN/postinst"

echo "==> 打包"
OUT="$ROOT/packages/$NAME-$VER-测试-$SUFFIX.deb"
mkdir -p "$ROOT/packages"
rm -f "$OUT"
dpkg-deb -b --root-owner-group -Zgzip "$WORK/root" "$OUT" >/dev/null
echo "==> $OUT"
dpkg-deb -I "$OUT" | sed -n '1,10p'
