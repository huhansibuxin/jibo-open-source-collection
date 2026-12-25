#!/usr/bin/env python3
"""生成 1.0.0 的元数据、设置页 Root.plist 和图标。

设计原则（和 JiboSplit 一致）：
  - Root.plist 里的每个 key 都必须在 JBSCommon.m 的 JBSQuickSeedDefaults()
    里有对应的种子值。Root.plist 的 default 只是设置页显示用，
    偏好域里没有键时 CFPreferences 返回 NO/0，不是 default。
    Tests/test_prefs_contract.py 会把这两边对照检查。
  - 图标由 tools/render_icon.py 在本地确定性绘制并编码成 PNG，
    不再从 Assets/*.b64 解码 —— 二进制资产走过文本渠道会被静默改坏，
    而「PNG magic + 宽高」这两项校验拦不住（本次真实翻车：
    本地 87pt 2544B，CI 解码出来 2035B，宽高都对、PNG 也合法，像素却变了）。
    确定性渲染的副产品：任何机器上产出的 PNG 逐字节相同，可以放心断言 sha256。
"""
from pathlib import Path
import hashlib
import plistlib
import re
import shutil
import sys

p = Path(__file__).resolve().parent

def _version_from_control():
    """版本号只认 control 一个地方。之前写死 '1.0.0'，改版本时会被这个生成器
    悄悄改回去 —— 打出来的包永远叫 1.0.0。"""
    ctrl = p / 'control'
    if ctrl.exists():
        m = re.search(r'(?m)^Version:\s*(\S+)', ctrl.read_text())
        if m:
            return m.group(1)
    return '1.0.0'


VERSION = _version_from_control()
BUNDLE_VERSION = '1'
PREFS_CLASS = 'JiboQuickPrefsController'
DOMAIN = 'com.jiboteng.quick'
NOTIFY = 'com.jiboteng.quick/preferences'

BUNDLE_DIR = 'layout/Library/PreferenceBundles/JiboQuickPrefs.bundle'
ENTRY_DIR = 'layout/Library/PreferenceLoader/Preferences'
ICON = 'JiboQuickIcon'

PLISTS = {}


def add_plist(path, data):
    PLISTS[path] = data


def b(spec):
    """Switch cell helper."""
    return dict(spec, cell='PSSwitchCell', defaults=DOMAIN, PostNotification=NOTIFY)


ROOT_ITEMS = [
    {'cell': 'PSGroupCell', 'label': '基础',
     'footerText': '打开后注销一次桌面（respring），SpringBoard 才会加载插件。'},
    b({'label': '启用季伯快捷', 'key': 'Enabled', 'default': True}),

    {'cell': 'PSGroupCell', 'label': '短柄',
     'footerText': '桌面边缘那根短柄。点一下弹出快捷面板；长按换边；上下拖动调位置。'
                   '打开「轻扫呼出」后改成从屏幕边缘往里一划才弹出，点按不再误触。'
                   '短柄长度就是实际像素长度，滑到哪根就多长，松手即生效。'
                   '「固定短柄位置」打开后，长按不再换边、上下拖动也不挪地方，'
                   '适合位置定好了不想再误碰的时候；轻扫和点击呼出不受影响。'
                   '「呼出触摸宽度」是从屏幕边缘往里多少 pt 算点中短柄：手指偏一点就落空就往大调，'
                   '嫌它挡住 App 贴边按钮就往小调，默认 24。'},
    {'cell': 'PSButtonCell', 'label': '呼出样式（短柄 / 悬浮球）', 'action': 'pickHandleStyle'},
    {'cell': 'PSSliderCell', 'label': '悬浮球直径', 'action': 'ballSizeSlider',
     'key': 'BallSize', 'min': 28, 'max': 64, 'default': 44, 'step': 2,
     'defaults': DOMAIN},
    b({'label': '短柄放在右边缘', 'key': 'HandleEdgeRight', 'default': True}),
    b({'label': '轻扫呼出（默认点击）', 'key': 'SwipeToOpen', 'default': False}),
    b({'label': '固定短柄位置', 'key': 'HandleLocked', 'default': False}),
    {'cell': 'PSSliderCell', 'label': '短柄长度', 'action': 'handleLengthSlider',
     'key': 'HandleLength', 'min': 24, 'max': 220, 'default': 140, 'step': 2,
     'defaults': DOMAIN},
    {'cell': 'PSSliderCell', 'label': '呼出触摸宽度', 'action': 'handleHotWidthSlider',
     'key': 'HandleHotWidth', 'min': 12, 'max': 96, 'default': 24, 'step': 4,
     'defaults': DOMAIN},
    {'cell': 'PSButtonCell', 'label': '短柄颜色', 'action': 'pickHandleColor'},
    {'cell': 'PSButtonCell', 'label': '隐藏短柄的应用（选择）', 'action': 'editHideApps'},
    b({'label': '截图时隐藏短柄', 'key': 'HideOnScreenshot', 'default': True}),

    {'cell': 'PSGroupCell', 'label': '快捷面板样式',
     'footerText': '面板是贴边的一条圆角卡片，行高决定每行的厚薄与整条面板的长短。'
                   '36～60 都是实际生效的厚度，往左更紧凑、往右更好点。'
                   '「面板主题」有 9 款：深色玻璃 / 液态玻璃 / 纯黑 OLED / 浅色磨砂 / '
                   '跟随短柄色 / 霓虹描边 / 日落琥珀 / 雾紫星夜 / 穿越火线怀旧频道。'},
    {'cell': 'PSSliderCell', 'label': '行高', 'action': 'rowHeightSlider',
     'key': 'RingItemDiameter', 'min': 36, 'max': 60, 'default': 46, 'step': 1,
     'defaults': DOMAIN},
    b({'label': '震动反馈', 'key': 'HapticEnabled', 'default': True}),
    b({'label': '面板居中显示（横屏 / iPad 用）', 'key': 'PanelCentered', 'default': False}),
    {'cell': 'PSButtonCell', 'label': '面板主题', 'action': 'pickPanelTheme'},
    {'cell': 'PSButtonCell', 'label': '面板顺序（拖动排序）', 'action': 'editOrder'},

    {'cell': 'PSGroupCell', 'label': '面板分页',
     'footerText': '一条贴边面板最多竖着排几行，超了就分成第 2 页、第 3 页，'
                   '点面板顶部翻页条左右两角翻。'
                   '行数多、每行又高的话整条面板会很长，按自己手感调。'},
    {'cell': 'PSSliderCell', 'label': '每页显示行数', 'action': 'panelPerPageSlider',
     'key': 'PanelPerPage', 'min': 4, 'max': 20, 'default': 6, 'step': 1,
     'defaults': DOMAIN},

    {'cell': 'PSGroupCell', 'label': '面板里的动作',
     'footerText': '关掉不需要的，关掉的面板里就不出现——这一组开关是真管用的。'
                   '最上面两条是滑条：音量、亮度，直接在胶囊轨道上左右拖，'
                   '轨道正中间显示百分比；点一下不会跳到头，只有拖动才改。'
                   '音量改的是媒体音量（和控制中心那根一样），不影响铃声和静音开关。'
                   '扫码/付款/乘车都走各应用自己的 URL scheme，对应应用没装就没反应，属正常。'
                   '三个双入口动作：扫一扫、付款码、收款码——点=主用那家，长按=支付宝，'
                   '行尾的「长按支付宝」是常显的，不然没人知道还有长按。'
                   '面板一行行往下排，超过「每页行数」就分成第 2 页：点面板顶部的翻页条左右两角，'
                   '或者直接在面板里左右一划都能翻。顶上那条分段指示就是现在的页码。'
                   '「面板顺序（拖动排序）」里按住右侧 ≡ 上下拖，排完点保存，回桌面点短柄立刻生效。'
                   '另外两个长按：剪贴板长按清空历史、截屏长按框选区域；'
                   '这两行的行尾小字默认不显示，想让它出现就打开下面这一项。'},
    b({'label': '面板行尾显示长按提示', 'key': 'ShowHoldHint', 'default': True}),
    b({'label': '音量滑条（轨道上左右拖）', 'key': 'ActionVolume', 'default': True}),
    b({'label': '亮度滑条（轨道上左右拖）', 'key': 'ActionBrightness', 'default': True}),
    b({'label': '扫一扫（微信 / 支付宝）', 'key': 'ActionScan', 'default': True}),
    b({'label': '付款码（微信 / 支付宝）', 'key': 'ActionPay', 'default': True}),
    b({'label': '乘车码（支付宝）', 'key': 'ActionTransit', 'default': True}),
    b({'label': '收款码（点=本地码图/微信直达，长按=支付宝）', 'key': 'ActionMyQR', 'default': True,
       'hint': '把收款码图片（微信 → 我 → 服务 → 收付款 → 二维码收款 → 保存图片）'
               '用 Filza 放进 /var/mobile/Library/JiboQuick/，命名 myqr.png。'
               '放好后点「收款码」直接全屏亮出这张图给客人扫，不打开微信、不受微信版本影响。'
               '没有这张图时自动打开微信「收付款」并替你点「收款」，一步到收款码；'
               '微信版本对不上就停在收付款页，点一下「收款」即可。长按一律是支付宝收款码。'}),
    b({'label': '剪贴板历史', 'key': 'ActionClipboard', 'default': True}),
    b({'label': '截屏', 'key': 'ActionScreenshot', 'default': True}),
    b({'label': '长截图（滑完自动拼成一张）', 'key': 'ActionLongShot', 'default': True,
       'hint': '点一下顶部先倒计时 3 秒，然后开始采集；自己往上滑页面，'
               '手停下来 2 秒自动结束并拼成长图存进相册。'
               '录屏被系统拒绝时会自动回退成逐帧抓屏，同样能用。'}),
    b({'label': '手电筒', 'key': 'ActionTorch', 'default': False}),
    b({'label': '录屏', 'key': 'ActionRecord', 'default': True}),
    b({'label': '静音 / 响铃切换', 'key': 'ActionMute', 'default': True}),
    b({'label': '设置', 'key': 'ActionSettings', 'default': False}),
    b({'label': '注销（重载插件，不重启桌面）', 'key': 'ActionRespring', 'default': False}),
    {'cell': 'PSGroupCell', 'label': '收款码图片',
     'footerText': '自己挑一张收款码图片，点面板里的「收款码」就全屏亮出来给客人扫 —— '
                   '不打开微信、不等冷启动、不受微信版本影响，最稳的一条。'
                   '图片来自相册：微信 → 我 → 服务 → 收付款 → 二维码收款 → 保存收款码，'
                   '点下面「选一张收款码图片」挑进来即可。'
                   '相册选图那条打不开时，用「从剪贴板导入」：相册里打开收款码图片 → 长按拷贝 → 回来点它。'
                   '没有图片时，点「收款码」才会去调微信（会停在收付款页或直接到收款页）。'},
    {'cell': 'PSButtonCell', 'label': '选一张收款码图片（从相册）', 'action': 'pickMyQRImage'},
    {'cell': 'PSButtonCell', 'label': '从剪贴板导入收款码', 'action': 'pasteMyQRImage'},
    {'cell': 'PSButtonCell', 'label': '删除已选的收款码图片', 'action': 'clearMyQRImage'},
    {'cell': 'PSButtonCell', 'label': '查看当前有没有收款码图片', 'action': 'checkMyQRImage'},

    {'cell': 'PSGroupCell', 'label': '注销怎么走',
     'footerText': '彻底注销（默认）：跟 CCRespring 一样起 killall SpringBoard，'
                   '桌面真重启，App 全断，3–8 秒回桌面。'
                   'ldrestart：用户空间整体重启，最彻底也最慢（10–25 秒）。'},
    {'cell': 'PSButtonCell', 'label': '注销方式', 'action': 'pickRespringMode'},

    {'cell': 'PSGroupCell', 'label': '自定义槽位',
     'footerText': '面板最下面多两行，填什么都行：点「从应用列表选」直接挑 App（会自动带上图标），'
                   '也可以手填 App 的显示名（如「微信」）、'
                   'bundle id（如 com.tencent.xin），或者一段 URL / 快捷指令'
                   '（如 shortcuts://run-shortcut?name=上班打卡）。'
                   '名称留空就显示「自定义一」到「自定义五」。'
                   '上面那个「预启动」打开后，面板一展开就在后台把 App 冷启动好（不上屏），'
                   '点的时候基本是秒开；介意占内存或耗电可以关掉，关掉就是点下去才启动。'},
    b({'label': '面板展开时预启动（更快）', 'key': 'PrewarmCustom', 'default': True}),
    b({'label': '启用自定义槽一', 'key': 'ActionCustom1', 'default': False}),
    {'cell': 'PSEditTextCell', 'label': '自定义一 · 名称', 'key': 'Custom1Title',
     'placeholder': '自定义一',
     'hint': '面板那一行显示的字，留空就是「自定义一」。'},
    {'cell': 'PSButtonCell', 'label': '自定义一 · 从应用列表选', 'action': 'pickCustom1App'},
    {'cell': 'PSEditTextCell', 'label': '自定义一 · 打开什么（也可手填）', 'key': 'Custom1Target',
     'placeholder': '微信 / com.tencent.xin / https://…',
     'hint': 'App 显示名、bundle id，或一段 URL / shortcuts://run-shortcut?name=名字。'},
    b({'label': '启用自定义槽二', 'key': 'ActionCustom2', 'default': False}),
    {'cell': 'PSEditTextCell', 'label': '自定义二 · 名称', 'key': 'Custom2Title',
     'placeholder': '自定义二',
     'hint': '面板那一行显示的字，留空就是「自定义二」。'},
    {'cell': 'PSButtonCell', 'label': '自定义二 · 从应用列表选', 'action': 'pickCustom2App'},
    {'cell': 'PSEditTextCell', 'label': '自定义二 · 打开什么（也可手填）', 'key': 'Custom2Target',
     'placeholder': '支付宝 / com.eg.android.AlipayGphone',
     'hint': 'App 显示名、bundle id，或一段 URL / shortcuts://run-shortcut?name=名字。'},
    b({'label': '启用自定义槽三', 'key': 'ActionCustom3', 'default': False}),
    {'cell': 'PSEditTextCell', 'label': '自定义三 · 名称', 'key': 'Custom3Title',
     'placeholder': '自定义三',
     'hint': '面板那一行显示的字，留空就是「自定义三」。'},
    {'cell': 'PSButtonCell', 'label': '自定义三 · 从应用列表选', 'action': 'pickCustom3App'},
    {'cell': 'PSEditTextCell', 'label': '自定义三 · 打开什么（也可手填）', 'key': 'Custom3Target',
     'placeholder': '支付宝 / com.eg.android.AlipayGphone',
     'hint': 'App 显示名、bundle id，或一段 URL / shortcuts://run-shortcut?name=名字。'},
    b({'label': '启用自定义槽四', 'key': 'ActionCustom4', 'default': False}),
    {'cell': 'PSEditTextCell', 'label': '自定义四 · 名称', 'key': 'Custom4Title',
     'placeholder': '自定义四',
     'hint': '面板那一行显示的字，留空就是「自定义四」。'},
    {'cell': 'PSButtonCell', 'label': '自定义四 · 从应用列表选', 'action': 'pickCustom4App'},
    {'cell': 'PSEditTextCell', 'label': '自定义四 · 打开什么（也可手填）', 'key': 'Custom4Target',
     'placeholder': 'App 名字 / com.xxx.yyy / https://…',
     'hint': 'App 显示名、bundle id，或一段 URL / shortcuts://run-shortcut?name=名字。'},
    b({'label': '启用自定义槽五', 'key': 'ActionCustom5', 'default': False}),
    {'cell': 'PSEditTextCell', 'label': '自定义五 · 名称', 'key': 'Custom5Title',
     'placeholder': '自定义五',
     'hint': '面板那一行显示的字，留空就是「自定义五」。'},
    {'cell': 'PSButtonCell', 'label': '自定义五 · 从应用列表选', 'action': 'pickCustom5App'},
    {'cell': 'PSEditTextCell', 'label': '自定义五 · 打开什么（也可手填）', 'key': 'Custom5Target',
     'placeholder': 'App 名字 / com.xxx.yyy / https://…',
     'hint': 'App 显示名、bundle id，或一段 URL / shortcuts://run-shortcut?name=名字。'},

    {'cell': 'PSGroupCell', 'label': '剪贴板历史',
     'footerText': '只记录纯文本和链接。图片、文件、密码管理器标记的敏感内容、'
                   '验证码形态的短数字都不记录。上限 200 条 / 2MB，超出自动淘汰最老的。'},
    b({'label': '记录剪贴板历史', 'key': 'ClipHistoryEnabled', 'default': True}),
    b({'label': '公开读取兜底（历史一直空白时才开）', 'key': 'ClipPublicRead', 'default': False}),
    {'cell': 'PSButtonCell', 'label': '保留条数上限：200', 'action': 'cycleClipMax'},
    {'cell': 'PSButtonCell', 'label': '查看已存条数与占用', 'action': 'showStats'},
    {'cell': 'PSButtonCell', 'label': '清空剪贴板历史', 'action': 'clearClipboard'},

    {'cell': 'PSGroupCell', 'label': '操作'},
    {'cell': 'PSButtonCell', 'label': '立即弹出快捷面板', 'action': 'openNow'},
    {'cell': 'PSButtonCell', 'label': '恢复短柄默认位置', 'action': 'resetHandlePosition'},
    {'cell': 'PSButtonCell', 'label': '查看本版更新内容', 'action': 'showUpdateNotes'},
    {'cell': 'PSButtonCell', 'label': '查看运行日志', 'action': 'showLog'},

    {'cell': 'PSGroupCell', 'label': '说明与帮助',
     'footerText': '季伯快捷 · 由 季伯腾 制作。赞助后输入激活码启用全部功能；QQ群：934601686；源：xiaohuoche1.github.io/jibo-repo。'},
    {'cell': 'PSButtonCell', 'label': '导出配置（复制到剪贴板）', 'action': 'copyConfig'},
    {'cell': 'PSButtonCell', 'label': '导入配置（从剪贴板粘贴）', 'action': 'importConfig'},
    {'cell': 'PSButtonCell', 'label': '使用说明', 'action': 'showGuide'},
    {'cell': 'PSButtonCell', 'label': '输入激活码', 'action': 'activateLicense'},
    {'cell': 'PSButtonCell', 'label': '支持作者（赞助 / 反馈）', 'action': 'showSponsor'},
    {'cell': 'PSButtonCell', 'label': '加入 QQ 群 934601686', 'action': 'joinQQGroup'},
    {'cell': 'PSButtonCell', 'label': '添加作者源（Sileo）', 'action': 'openAuthorRepo'},
]

add_plist(BUNDLE_DIR + '/Root.plist', {'title': '季伯快捷', 'items': ROOT_ITEMS})

add_plist(BUNDLE_DIR + '/Info.plist', {
    'CFBundleDevelopmentRegion': 'zh_CN',
    'CFBundleDisplayName': '季伯快捷',
    'CFBundleIdentifier': 'com.jiboteng.quick.prefs',
    'CFBundleInfoDictionaryVersion': '6.0',
    'CFBundleName': '季伯快捷',
    'CFBundlePackageType': 'BNDL',
    'CFBundleShortVersionString': VERSION,
    'CFBundleSignature': '????',
    'CFBundleVersion': BUNDLE_VERSION,
    'CFBundleExecutable': 'JiboQuickPrefs',
    'NSPrincipalClass': PREFS_CLASS,
})

# 入口必须带 detail + isController：这台机的 PreferenceLoader 只认这条
# （去掉 detail 后整行在设置里都不显示了，1.0.7 实测）。
# 之前点行闪退跟这里无关，真因是面板里自造的 cell 被 季伯归类 当成控制器实例化，
# 那一块在 1.0.7 已经从根上去掉（面板只用系统 cell）。
add_plist(ENTRY_DIR + '/JiboQuick.plist', {'entry': {
    'bundle': 'JiboQuickPrefs',
    'cell': 'PSLinkCell',
    'detail': PREFS_CLASS,
    'isController': True,
    'label': '季伯快捷',
    'icon': ICON + '.png',
}})


def generate_icons():
    """三张 29/58/87 方图，全部由 tools/render_icon.py 现场绘制。

    校验只留「渲染器是否真的产出了合法 PNG」：
      - PNG magic
      - 头里的宽高 == 目标尺寸
      - 颜色类型必须是 6（RGBA 8bit），否则设置页可能在老系统上画不出来
    像素内容本身由 Tests/test_icon.py 保证 —— 那层才检查中心点颜色、
    圆角透明度这些真正说明"图对不对"的东西。
    """
    sys.path.insert(0, str(p / 'tools'))
    from render_icon import icon_png   # noqa: E402

    dest = p / BUNDLE_DIR
    dest.mkdir(parents=True, exist_ok=True)
    (p / ENTRY_DIR).mkdir(parents=True, exist_ok=True)

    specs = [('@3x', 87), ('@2x', 58), ('', 29)]
    for suffix, size in specs:
        data = icon_png(size)
        assert data[:8] == b'\x89PNG\r\n\x1a\n', f'renderer produced non-PNG for {size}'
        w = int.from_bytes(data[16:20], 'big')
        h = int.from_bytes(data[20:24], 'big')
        assert w == size and h == size, f'renderer produced {w}x{h}, expected {size}x{size}'
        assert data[25] == 6, f'renderer emitted colour type {data[25]}, expected 6 (RGBA)'
        name = ICON + suffix + '.png'
        (dest / name).write_bytes(data)
        # PreferenceLoader 从入口目录找图标，Preferences 从 bundle 找 —— 两处都要放
        shutil.copyfile(dest / name, p / ENTRY_DIR / name)
        print(f'  {name}: {size}x{size} {len(data)}B '
              f'sha256={hashlib.sha256(data).hexdigest()[:12]}')
    print(f'icons: {len(specs)}/{len(specs)}')
    return len(specs)


CONTROL = f'''Package: com.jiboteng.quick
Name: 季伯快捷
Version: {VERSION}
Architecture: iphoneos-arm64
Description: 此为赞助插件进群找群主获取激活码，不限赞助金额，随意即可。
 季伯快捷 —— 屏幕边缘一根短柄，点开是贴边的快捷面板：
 扫一扫 / 付款码 / 乘车码 / 剪贴板 / 截屏 / 手电 / 录屏 / 静音，一列点哪个执行哪个。
 短柄点按呼出，长按换边，上下拖动调位置，重启后仍记得；
 可指定在某些应用（默认相机）里自动隐藏短柄。
 剪贴板历史常驻记录纯文本与链接，左滑可固定或删除。
 面板会显示动作状态：手电开着、已静音、正在录屏时，对应那行亮起小圆点。
 长按「截屏」直接进区域截屏，长按「剪贴板」一键清空历史。
 触感反馈（面板展开、选中、长按）可在设置里开关。
 行高、短柄长度都是滑动条，数值就是实际生效尺寸。
 面板可加两个自定义槽位，绑任意 App、bundle id 或 URL / 快捷指令。
 面板里可放「注销」：一点即注销，插件按新配置重载；桌面进程不退出、App 不关。
 剪贴板历史标注来源 App；整套配置可导出成一段文本、再导入还原。
 面板支持居中显示（横屏 / iPad 更合适）。
 适配 iOS 15.0 - 17.3.1，无根（Dopamine 等）/ 隐根（roothide）双包可选。
Maintainer: 季伯腾
Author: 季伯腾
Section: Tweaks
Depends: mobilesubstrate, preferenceloader, firmware (>= 15.0), firmware (<= 17.3.1)
'''


def generate():
    n = generate_icons()
    for path, data in PLISTS.items():
        f = p / path
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_XML, sort_keys=False))
    (p / 'control').write_text(CONTROL)
    (p / 'dist').mkdir(exist_ok=True)
    print(f'Generated {VERSION} metadata, {len(PLISTS)} plists, {n} icons; nothing installed.')


if __name__ == '__main__':
    generate()