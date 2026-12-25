from PIL import Image, ImageDraw
import math
STEPS=[('M',(10.0,6.0)),('L',(29.0,6.0)),('C',(31.6,6.0,33.3,7.5,33.3,10.0)),('C',(33.3,12.5,31.6,14.0,29.0,14.0)),
       ('L',(10.0,14.0)),('C',(9.9,17.0,8.0,19.3,5.4,19.3)),('C',(2.5,19.3,0.7,17.1,0.7,14.2)),
       ('C',(0.7,12.5,1.1,11.1,1.8,10.0)),('C',(1.1,8.9,0.7,7.5,0.7,5.8)),('C',(0.7,2.9,2.5,0.7,5.4,0.7)),
       ('C',(8.0,0.7,9.9,3.0,10.0,6.0))]
BG=(42,51,66,255); WHITE=(247,252,249,255); MINT=(77,224,143,255); GLOSS=(190,255,222,255)
def path():
    out=[];cur=None
    for st in STEPS:
        if st[0]=='M': cur=st[1]; out.append(cur)
        elif st[0]=='L':
            a=cur;b=st[1]
            for i in range(1,25):
                t=i/24; out.append((a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t))
            cur=b
        else:
            a=cur;q=st[1];c1=(q[0],q[1]);c2=(q[2],q[3]);b=(q[4],q[5])
            for i in range(1,41):
                t=i/40;u=1-t
                out.append((u**3*a[0]+3*u*u*t*c1[0]+3*u*t*t*c2[0]+t**3*b[0],
                            u**3*a[1]+3*u*u*t*c1[1]+3*u*t*t*c2[1]+t**3*b[1]))
            cur=b
    return out
def render(px,level=0.73,ss=8):
    S=px*ss
    im=Image.new('RGBA',(S,S),(0,0,0,0)); d=ImageDraw.Draw(im)
    d.rounded_rectangle([0,0,S-1,S-1],radius=int(S*0.225),fill=BG)
    # 骨形占宽 0.62，居中
    w=0.62*S; u=w/33.3
    ox=(S-34*u)/2; oy=(S-20*u)/2
    P=[(ox+x*u,oy+y*u) for x,y in path()]
    d.polygon(P,fill=BG)                          # 空槽露底色
    d.line(P+[P[0]],fill=WHITE,width=max(2,int(1.05*u)),joint='curve')  # 白色描边
    fillmask=Image.new('L',(S,S),0)
    ImageDraw.Draw(fillmask).rectangle([0,0,ox+34.0*level*u,S],fill=255)
    from PIL import ImageChops
    mintimg=Image.new('RGBA',(S,S),(0,0,0,0)); ImageDraw.Draw(mintimg).polygon(P,fill=MINT)
    mintimg.putalpha(ImageChops.multiply(mintimg.getchannel('A'),fillmask))
    im.alpha_composite(mintimg)
    # 高光
    arc=[(ox+(5.35+3.00*math.cos(math.radians(155+140*i/22)))*u,
          oy+(5.40+3.00*math.sin(math.radians(155+140*i/22)))*u) for i in range(23)]
    d.line(arc,fill=GLOSS,width=max(2,int(0.70*u)),joint='curve')
    return im.resize((px,px),Image.LANCZOS)
if __name__=='__main__':
    import sys,os
    out='layout/Library/PreferenceLoader/Preferences'
    for px,suf in ((29,''),(58,'@2x'),(87,'@3x')):
        render(px).save(f'{out}/JiboBatteryIcon{suf}.png')
    render(256).save('/home/user/Doubao/chats/38458233331562498/预览/插件图标-256.png')
    for bg,name in (((255,255,255),'浅色'),((28,28,30),'深色')):
        c=Image.new('RGBA',(300,300),bg+(255,)); c.alpha_composite(render(256),(22,22))
        c.save(f'/home/user/Doubao/chats/38458233331562498/预览/插件图标-{name}.png')
    print('ok')
