#!/usr/bin/env python3
"""Generate a template PNG from the supplied artwork; no shape redrawing."""
import pathlib,plistlib,base64,hashlib,json
from PIL import Image,ImageOps
P=pathlib.Path(__file__).resolve().parents[1]
source=P/'reference/popup_original.jpeg'
position_reference=P/'reference/position_reference.jpeg'
with Image.open(source) as im: gray=ImageOps.exif_transpose(im).convert('L')
assert gray.size==(688,688)
alpha=ImageOps.invert(gray).point(lambda a: 0 if a<12 else min(255,round((a-12)*255/220)))
template=Image.new('RGBA',gray.size,(0,0,0,0));template.putalpha(alpha)
folder=P/'layout/Library/MobileSubstrate/DynamicLibraries/JiboBatteryIconResources.bundle';folder.mkdir(parents=True,exist_ok=True)
template.save(folder/'PopupGlyph.png')
(folder/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'local.jibo.batteryicon.resources','CFBundleName':'JiboBatteryIconResources','CFBundlePackageType':'BNDL','CFBundleShortVersionString':'0.1.4','CFBundleVersion':'0.1.4'},sort_keys=False))
# Overlay only the reference-position label in the middle cell; the original artwork is unchanged.
rect=(round(688*.22),round(688*.445),round(688*.78),round(688*.555))
region=alpha.crop(rect)
ink_fraction=sum(1 for value in region.getdata() if value>24)/(region.width*region.height)
(P/'audit/popup_asset.json').write_text(json.dumps({'source_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),'template_sha256':hashlib.sha256((folder/'PopupGlyph.png').read_bytes()).hexdigest(),'template_dimensions':gray.size,'central_cell_text_rect':[.22,.445,.56,.11],'central_cell_center':[.5,.5],'position_reference_sha256':hashlib.sha256(position_reference.read_bytes()).hexdigest(),'ink_coverage_fraction':round(ink_fraction,6),'text_region_max_alpha':region.getextrema()[1],'source_artwork_preserved':True,'white_background_removed':True,'runtime_tested':False},indent=2)+'\n')
uri='data:image/png;base64,'+base64.b64encode((folder/'PopupGlyph.png').read_bytes()).decode()
page='''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>季伯电池图标 0.1.4</title><style>
*{box-sizing:border-box}body{margin:0;padding:28px;background:#edf0f5;color:#171a23;font-family:-apple-system,BlinkMacSystemFont,sans-serif}main{max-width:920px;margin:auto}h1{font-size:27px;margin:0 0 8px}.sub{color:#6a7280;line-height:1.6}.grid{display:grid;grid-template-columns:1fr 1fr;gap:20px;margin-top:24px}.example{background:#fff;border-radius:26px;padding:22px;text-align:center}.dark{background:#191a1e;color:#f3f4f7}.mode{font-size:16px;font-weight:600}.art{position:relative;width:280px;height:280px;margin:20px auto 10px;border-radius:24px;background:#fff}.dark .art{background:#1c1c1e}.art img{display:block;width:100%;height:100%}.dark .art img{filter:invert(1)}.percent{position:absolute;left:22%;top:44.5%;width:56%;height:11%;display:flex;align-items:center;justify-content:center;font-size:18px;font-weight:600;white-space:nowrap}.hint{font-size:13px;opacity:.6;line-height:1.6}.settings{margin-top:20px;background:#fff;border-radius:20px;padding:22px;line-height:1.8}.settings b{display:block}.settings small{color:#737a86}footer{font-size:13px;color:#727986;line-height:1.7;margin-top:22px}@media(max-width:720px){body{padding:20px}.grid{grid-template-columns:1fr}.art{max-width:100%}}@media(prefers-color-scheme:dark){body{background:#101116;color:#f3f4f7}.settings{background:#202127}.sub,footer{color:#a7aebb}}</style><main><h1>季伯电池图标 · 0.1.4</h1><div class="sub">点击状态栏电池 → 居中弹出真实电量<br>新圆形图案 · 电量标注放在图案中央格 · 文字颜色随浅深色自适应 · 点弹窗关闭 / 3 秒后自动收起</div><div class="grid">'''
for dark,label in [(False,'浅色模式'),(True,'深色模式')]:
 page+=f'<section class="example {"dark" if dark else ""}"><div class="mode">{label}</div><div class="art"><img src="{uri}"><div class="percent">当前电量：100%</div></div><div class="hint">示例读数 100%<br>实际安装后读取点击时的原生电量</div></section>'
page+='</div><section class="settings"><b>设置页 · 0.1.4</b>启用图标　<span style="color:#2ecf57">开启</span><br><small>截图中「安装提示」整组已删除，保留原有开关和显示说明。满电到 100% 时自动停止充电脉冲动画。</small></section><footer>外观示意，不是手机实装截图。状态栏电池造型和尺寸沿用 test4；新增点击电量弹窗、浅深色自适应及满电停动画逻辑。尚未执行 iOS 设备安装或触摸测试。</footer></main></html>'
(P/'preview.html').write_text(page)
# Preserve the supplied WeChat payment card byte-for-byte and add a real QQ deep link.
import shutil
sponsor=P/'reference/wechat_sponsor_original.jpeg'
assert sponsor.is_file()
shutil.copyfile(sponsor,folder/'SponsorWeChat.jpeg')
qq='mqqapi://card/show_pslcard?src_type=internal&version=1&uin=934601686&card_type=group&source=external'
support='''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>季伯电池图标 · 支持作者</title><style>body{margin:0;background:#f2f5f4;color:#202522;font-family:-apple-system,BlinkMacSystemFont,sans-serif;text-align:center;padding:24px}.card{max-width:520px;margin:0 auto;background:white;border-radius:20px;padding:20px}img{width:100%;height:auto;border-radius:10px}a{display:block;margin:18px 0;padding:15px;background:#12b76a;color:white;border-radius:12px;text-decoration:none;font-weight:700}small{color:#66736b}</style><main class="card"><h1>赞助一下（喝杯饮料）</h1><p>感谢支持季伯电池图标的持续维护</p><img src="SponsorWeChat.jpeg" alt="微信支付赞助二维码"><a href="QQURL">加入 QQ交流群 · 934601686</a><small>点击链接尝试用 QQ 打开群资料；需安装 QQ，并以群内审核/容量为准。</small></main></html>'''.replace('QQURL',qq.replace('&','&amp;'))
(P/'support.html').write_text(support)
(folder/'Support.html').write_text(support)
(P/'audit/support_assets.json').write_text(json.dumps({'wechat_source_sha256':hashlib.sha256(sponsor.read_bytes()).hexdigest(),'bundle_image_sha256':hashlib.sha256((folder/'SponsorWeChat.jpeg').read_bytes()).hexdigest(),'support_page_has_group_link':qq in support,'group_number':'934601686','wechat_image_preserved_byte_for_byte':sponsor.read_bytes()==(folder/'SponsorWeChat.jpeg').read_bytes(),'runtime_tested':False},ensure_ascii=False,indent=2)+'\n')
sponsor_uri='data:image/jpeg;base64,'+base64.b64encode(sponsor.read_bytes()).decode()
support_preview=f'''<section class="settings" style="margin-top:20px;text-align:center"><b>支持作者</b><p>赞助一下（喝杯饮料）</p><img src="{sponsor_uri}" alt="微信支付赞助二维码" style="display:block;width:min(100%,340px);height:auto;margin:12px auto;border-radius:12px"><a href="{qq.replace('&','&amp;')}" style="display:block;background:#12b76a;color:white;padding:14px;border-radius:12px;text-decoration:none;font-weight:700">加入 QQ交流群 · 934601686</a><small>示意预览，QQ 链接需在设备上由 QQ 打开。</small></section>'''
preview=(P/'preview.html').read_text()
preview=preview.replace('<footer>',support_preview+'<footer>')
(P/'preview.html').write_text(preview)
print(json.dumps({'generated':str(folder),'source_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),'text_area':rect,'text_area_max_alpha':region.getextrema()[1],'sponsor_bytes':sponsor.stat().st_size,'qq_link':qq},indent=2))
