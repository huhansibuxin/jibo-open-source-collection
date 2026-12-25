# -*- coding: utf-8 -*-
# 数字落点检查：红=普通态锚点，蓝=充电态（gun 形状 tx+3.2）
ns = {}
exec(open('/tmp/gen_bikes.py', encoding='utf-8').read(), ns)
VEHICLES = ns['VEHICLES']; segments = ns['segments']; area = ns['area']
_inside = ns['_inside']; CJK = ns['CJK']
from PIL import Image, ImageDraw, ImageFont

# 候选锚点（设计坐标），统一落在实心下车身
ANCHOR = {
 '黑骑士': (16.8, 11.2), '九号': (16.8, 11.2), '小牛': (16.8, 11.2),
 '极核': (16.8, 11.2), '雅迪': (16.8, 11.2),
}
S = 20
W, H = 34*S, 20*S
fNum = ImageFont.truetype(CJK, int(3.4*S))
fLab = ImageFont.truetype(CJK, 22)

def draw_num(d, txt, cx, cy, fill):
    bb = d.textbbox((0,0), txt, font=fNum)
    tw, th = bb[2]-bb[0], bb[3]-bb[1]
    d.text((cx*S-tw/2-bb[0], cy*S-th/2-bb[1]), txt, font=fNum, fill=fill)

rows=[]
for label,name,seg,ink in VEHICLES:
    img = Image.new('RGB',(W,H),(255,255,255)); d=ImageDraw.Draw(img)
    for gx in range(0,35,2): d.line([gx*S,0,gx*S,H],fill=(238,238,244))
    for gy in range(0,21,2): d.line([0,gy*S,W,gy*S],fill=(238,238,244))
    segs=segments(seg)
    mask=Image.new('L',(W,H),0); md=ImageDraw.Draw(mask)
    for s in segs:
        pp=[(p[0]*S,p[1]*S) for p in s]
        if len(pp)>=3: md.polygon(pp,fill=255)
    for s in segs:
        if area(s)>=0 or len(s)<3: continue
        cx=sum(p[0] for p in s)/len(s); cy=sum(p[1] for p in s)/len(s)
        if any(area(o)>0 and _inside(cx,cy,o) for o in segs):
            md.polygon([(p[0]*S,p[1]*S) for p in s],fill=0)
    col=tuple(int(c*255) for c in ink)
    img.paste(Image.new('RGBA',(W,H),col+(255,)),(0,0),mask)
    ax,ay=ANCHOR[label]
    draw_num(d,'73',ax,ay,(220,40,40))
    draw_num(d,'73',ax+3.2,ay,(30,90,220))
    rows.append((label,img))

pad=16
out=Image.new('RGB',(W+2*pad,len(rows)*(H+40)+20),(245,245,247))
od=ImageDraw.Draw(out); y=14
for label,img in rows:
    od.text((pad,y),label+'  红=普通 蓝=充电',font=fLab,fill=(30,30,36))
    out.paste(img,(pad,y+30)); y+=H+40
out.save('/home/user/Doubao/chats/38458233331562498/预览/数字落点检查.png')
print('saved')
