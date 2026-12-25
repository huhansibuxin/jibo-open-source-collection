#!/usr/bin/env python3
"""Use the production C path and geometry for PNG assets and preview."""
import pathlib,re,ctypes,subprocess,os
from PIL import Image,ImageDraw,ImageFont
P=pathlib.Path(__file__).resolve().parents[1]
B=pathlib.Path(os.environ.get('JB_BUILD','/tmp/jibo_battery_014_build'));B.mkdir(parents=True,exist_ok=True)
subprocess.run(['cc','-shared','-fPIC','-O2','-I'+str(P/'src'),str(P/'src/JBIconCore.c'),'-lm','-o',str(B/'core.so')],check=True)
class G(ctypes.Structure):
 _fields_=[('scale',ctypes.c_double),('x',ctypes.c_double),('y',ctypes.c_double),('fillWidth',ctypes.c_double),('valid',ctypes.c_int)]
core=ctypes.CDLL(str(B/'core.so'));core.JBIconCalculate.argtypes=[ctypes.c_double]*3;core.JBIconCalculate.restype=G
steps=[];points=[];current=(0,0)
for op,numbers in re.findall(r"\{'([MLCZ])',\{([^}]+)\}\}",(P/'src/JBIconCore.c').read_text()):
 v=list(map(float,numbers.split(',')));steps.append(op+' '.join(map(str,v[:{'M':2,'L':2,'C':6,'Z':0}[op]])))
 if op in 'ML':current=tuple(v[:2]);points.append(current)
 elif op=='C':
  x,y=current
  for i in range(1,25):
   t=i/24;s=1-t;points.append((s**3*x+3*s*s*t*v[0]+3*s*t*t*v[2]+t**3*v[4],s**3*y+3*s*s*t*v[1]+3*s*t*t*v[3]+t**3*v[5]))
  current=tuple(v[4:6])
 elif op=='Z':points.append(points[0])
path=' '.join(steps)
def icon(w,h,level=0.72,dark=False):
 ss=5;im=Image.new('RGBA',(w*ss,h*ss))
 # Evaluate production geometry at a valid status-bar size, then supersample.
 g=core.JBIconCalculate(26,26*h/w,level);assert g.valid
 factor=ss*w/26
 pts=[((g.x+x*g.scale)*factor,(g.y+y*g.scale)*factor) for x,y in points]
 fill=Image.new('RGBA',im.size);ImageDraw.Draw(fill).polygon(pts,fill=(46,207,87,255))
 cutoff=max(0,min(im.width,round((g.x+g.fillWidth*g.scale)*factor)))
 if level>0:im.paste(fill.crop((0,0,cutoff,im.height)),(0,0))
 ImageDraw.Draw(im).line(pts,fill=('#151515' if dark else '#f7f7f7'),width=max(1,round(1.05*g.scale*factor)),joint='curve')
 return im.resize((w,h),Image.Resampling.LANCZOS)
dest=P/'layout/Library/PreferenceLoader/Preferences';dest.mkdir(parents=True,exist_ok=True)
for n,suffix in [(29,''),(58,'@2x'),(87,'@3x')]:
 ss=5;im=Image.new('RGBA',(n*ss,n*ss));d=ImageDraw.Draw(im);d.rounded_rectangle((0,0,n*ss-1,n*ss-1),radius=n*ss*.23,fill='#222b3e')
 glyph=icon(round(n*ss*.90),round(n*ss*.53),.76)
 im.alpha_composite(glyph,((n*ss-glyph.width)//2,(n*ss-glyph.height)//2))
 im.resize((n,n),Image.Resampling.LANCZOS).save(dest/('JiboBatteryIcon'+suffix+'.png'))
def svg(dark,i,level=.72):
 g=core.JBIconCalculate(26,13,level)
 return f'<svg width="104" height="52" viewBox="0 0 26 13"><defs><clipPath id="c{i}"><rect x="0" y="0" width="{g.x+g.fillWidth*g.scale}" height="13"/></clipPath></defs><path transform="translate({g.x} {g.y}) scale({g.scale})" d="{path}" fill="none" stroke="{"#151515" if dark else "#f7f7f7"}" stroke-width="1.05"/><g clip-path="url(#c{i})"><path transform="translate({g.x} {g.y}) scale({g.scale})" d="{path}" fill="#2ecf57"/></g><path transform="translate({g.x} {g.y}) scale({g.scale})" d="{path}" fill="none" stroke="{"#151515" if dark else "#f7f7f7"}" stroke-width="1.05"/></svg>'
page='''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>季伯电池图标 test4</title><style>*{box-sizing:border-box}body{margin:0;background:#151923;color:#f6f7fb;font-family:-apple-system,sans-serif}main{width:860px;max-width:100%;margin:auto;padding:34px}h1{margin:0 0 10px;font-size:30px}.sub{color:#b8c2d6;line-height:1.7}.card{padding:26px;margin-top:20px;border-radius:22px;background:#273148}.light{background:#f3f5f9;color:#151515}.bar{display:flex;align-items:center;justify-content:space-between;font-size:24px;font-weight:600}.right{display:flex;align-items:center;gap:18px}.caption{margin-top:20px;font-size:15px;opacity:.7}.settings{display:flex;align-items:center;gap:16px}.settings img{width:58px;height:58px}footer{color:#b8c2d6;margin-top:22px;line-height:1.7;font-size:14px}</style><main><h1>季伯电池图标 · test4</h1><div class="sub">深浅底色自适应描边 · 原范围内放大约 4%–8% · 同款设置图标</div>'''
for dark,i,title in [(False,1,'深色底：白色描边'),(True,2,'浅色底：黑色描边')]:
 page+=f'<section class="card {"light" if dark else ""}"><div class="bar"><span>16:30</span><div class="right"><span>▂▄▆█</span><span>4G</span>{svg(dark,i)}</div></div><div class="caption">{title} · 72% 仅为示意，安装后使用原生真实电量</div></section>'
page+='<section class="card settings"><img src="layout/Library/PreferenceLoader/Preferences/JiboBatteryIcon@2x.png"><div>季伯电池图标<div class="caption" style="margin-top:5px">设置入口 · 纯配置页面，不加载旧设置二进制</div></div></section><footer>外观示意，非手机实装截图。PNG、SVG 均取自生产 C 路径与几何函数；颜色优先跟随原生状态栏前景色，不能保证所有第三方自定义状态栏均适配。未进行 iOS 真机验证。</footer></main></html>'
(P/'preview.html').write_text(page)
# Reproducible raster fallback, also available without browser rendering.
im=Image.new('RGB',(1100,630),'#151923');d=ImageDraw.Draw(im)
fontfile='/usr/share/fonts/ttf-dejavu/DejaVuSans.ttf'
font=ImageFont.truetype(fontfile,27) if pathlib.Path(fontfile).exists() else ImageFont.load_default(size=27)
small=ImageFont.truetype(fontfile,19) if pathlib.Path(fontfile).exists() else ImageFont.load_default(size=19)
d.text((48,35),'Jibo Battery Icon - test4',font=font,fill='white')
d.text((48,82),'Adaptive outline | Larger silhouette | Matching Settings icon',font=small,fill='#bac7dd')
for y,dark,bg,fg,label in [(135,False,'#273148','white','Dark background'),(310,True,'#f3f5f9','#151515','Light background')]:
 d.rounded_rectangle((40,y,1060,y+145),radius=25,fill=bg)
 d.text((70,y+35),'16:30',font=font,fill=fg);d.text((715,y+35),'4G',font=font,fill=fg)
 glyph=icon(156,78,.72,dark);im.paste(glyph,(840,y+27),glyph)
 d.text((70,y+95),label,font=small,fill=fg)
settings=Image.open(dest/'JiboBatteryIcon@3x.png').resize((58,58));im.paste(settings,(48,500),settings)
d.text((125,510),'Matching Settings icon - resource-only page',font=small,fill='white')
d.text((48,590),'Illustration only - NOT an installed iOS screenshot',font=small,fill='#bac7dd')
im.save(P/'preview.png')
print('Generated 29/58/87px matching icons, production-geometry HTML and PNG preview.')
