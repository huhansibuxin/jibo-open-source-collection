# -*- coding: utf-8 -*-
# 从当前编译用 C 数组渲染可爱五款（含右侧 D 形电池头），验证用。
import re,io
from PIL import Image,ImageDraw
ROOT="/home/user/Doubao/chats/38458233331562498"
s=io.open(ROOT+"/JiboBatteryIcon/src/JBIconCore.c",encoding="utf-8").read()
def extract(name):
    m=re.search(r'static const JBPathStep %s\[\]\s*=\s*\{'%re.escape(name),s)
    if not m: return []
    st=m.end();d=1;i=st
    while d:
        if s[i]=='{':d+=1
        elif s[i]=='}':d-=1
        i+=1
    return [(mm.group(1),[float(x) for x in mm.group(2).split(',')])
            for mm in re.finditer(r"\{'([MLCZ])',\{([^}]*)\}\}",s[st:i])]
def sample(steps):
    subs=[];cur=[];start=None;last=None
    def cubic(p0,p1,p2,p3,n=16):
        o=[]
        for i in range(1,n+1):
            t=i/n;mt=1-t
            o.append((mt**3*p0[0]+3*mt*mt*t*p1[0]+3*mt*t*t*p2[0]+t**3*p3[0],
                      mt**3*p0[1]+3*mt*mt*t*p1[1]+3*mt*t*t*p2[1]+t**3*p3[1]))
        return o
    for k,v in steps:
        if k=='M':
            if cur:subs.append(cur)
            cur=[(v[0],v[1])];last=(v[0],v[1]);start=last
        elif k=='L':cur.append((v[0],v[1]));last=(v[0],v[1])
        elif k=='C':
            p0=last;p1=(v[0],v[1]);p2=(v[2],v[3]);p3=(v[4],v[5])
            cur+=cubic(p0,p1,p2,p3);last=p3
        elif k=='Z':
            if start:cur.append(start)
            if cur:subs.append(cur);cur=[]
    if cur:subs.append(cur)
    return subs
SIL=sample(extract("JBCuteSilhouetteSteps"))
BODY=sample(extract("JBCuteBodySteps"))
FACES=[("笑脸","JBFaceSmileSteps",(255,255,255)),
       ("眨眼","JBFaceWinkSteps",(255,255,255)),
       ("爱心眼","JBFaceHeartSteps",(255,255,255)),
       ("墨镜","JBFaceCoolSteps",(28,28,34)),
       ("困困","JBFaceSleepySteps",(255,255,255))]
SLOT=(107,122,153); PINK=(236,108,150); INK=(22,22,28)
def render(scale, level=0.5):
    W,H=int(36*scale),int(20*scale)
    img=Image.new("RGBA",(W,H),(0,0,0,0));d=ImageDraw.Draw(img)
    # 空槽：整个剪影（机身+D头）蓝灰
    for sub in SIL:
        d.polygon([(x*scale,y*scale) for x,y in sub],fill=SLOT+(255,))
    # 填充：机身粉色，按 level 横向裁剪
    fillmask=Image.new("L",(W,H),0);fd=ImageDraw.Draw(fillmask)
    for sub in BODY:
        fd.polygon([(x*scale,y*scale) for x,y in sub],fill=255)
    clip=Image.new("L",(W,H),0);cd=ImageDraw.Draw(clip)
    cd.rectangle([0,0,int(34*level*scale),H],fill=255)
    fillmask=Image.composite(fillmask,Image.new("L",(W,H),0),clip)
    pink=Image.new("RGBA",(W,H),PINK+(255,))
    img=Image.composite(pink,img,fillmask)
    d=ImageDraw.Draw(img)
    # 描边：整个剪影
    for sub in SIL:
        d.line([(x*scale,y*scale) for x,y in sub],fill=INK+(255,),width=max(2,int(0.55*scale)),joint="curve")
    return img
def add_face(img,name,arr,color,scale):
    d=ImageDraw.Draw(img)
    for sub in sample(extract(arr)):
        d.polygon([(x*scale,y*scale) for x,y in sub],fill=color+(255,))
# 大图行
big=30; pad=24; labelh=34
tilew,tileh=int(36*big),int(20*big)
W=5*tilew+6*pad; H=tileh+labelh+pad
out=Image.new("RGB",(W,H),(245,245,247));od=ImageDraw.Draw(out)
from PIL import ImageFont
try: fnt=ImageFont.truetype("/usr/share/fonts/truetype/noto/NotoSansCJK-Bold.ttc",26)
except: fnt=ImageFont.load_default()
for i,(nm,arr,col) in enumerate(FACES):
    x=pad+i*(tilew+pad)
    t=render(big)
    add_face(t,nm,arr,col,big)
    out.paste(t,(x,labelh),t)
    od.text((x+6,6),nm,font=fnt,fill=(30,30,36))
# 25pt 实际比例行（25pt @3x =75px 宽对应 34 单位 -> scale≈2.2）
small=2.2; sw,sh=int(36*small),int(20*small)
rowH=sh+18
out2=Image.new("RGB",(W,H+rowH+10),(245,245,247));out2.paste(out,(0,0))
d2=ImageDraw.Draw(out2)
for i,(nm,arr,col) in enumerate(FACES):
    x=pad+i*(tilew+pad)
    t=render(small);add_face(t,nm,arr,col,small)
    out2.paste(t,(x,labelh+tileh+10),t)
out2.save(ROOT+"/预览/可爱五款_含D头.png")
print("saved 预览/可爱五款_含D头.png",out2.size)
