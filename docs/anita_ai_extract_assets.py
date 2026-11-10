# Crops Anita AI poses and the BagsakAni logo (see docs/anita_ai_assets.md).
# Usage: put the sticker sheet at ../images/3.webp and the logo at ../images/1.jpg
# relative to the working directory, then: python anita_ai_extract_assets.py OUT_DIR "62,186,158,288"

from PIL import Image, ImageFilter
from collections import deque
import sys, os
OUT=sys.argv[1]
def knockout(im, thr=232):
    im=im.convert('RGBA'); W,H=im.size; p=im.load()
    seen=bytearray(W*H); q=deque()
    def white(c): return c[0]>=thr and c[1]>=thr and c[2]>=thr
    for x in range(W):
        for y in (0,H-1): q.append((x,y))
    for y in range(H):
        for x in (0,W-1): q.append((x,y))
    while q:
        x,y=q.popleft(); i=y*W+x
        if seen[i]: continue
        seen[i]=1
        if not white(p[x,y]): continue
        p[x,y]=(255,255,255,0)
        for u,v in((x+1,y),(x-1,y),(x,y+1),(x,y-1)):
            if 0<=u<W and 0<=v<H and not seen[v*W+u]: q.append((u,v))
    # soften: semi-transparent for light edge pixels next to transparent
    a=im.split()[3]
    soft=a.filter(ImageFilter.MinFilter(3))
    edge=Image.eval(a,lambda v:v); 
    for y in range(H):
        for x in range(W):
            r,g,b,al=p[x,y]
            if al and soft.getpixel((x,y))==0:
                lum=(r+g+b)/3
                if lum>200: p[x,y]=(r,g,b,int(255*max(0,min(1,(255-lum)/55))))
    return im.crop(im.getbbox())
def pad_square(im, pad=0.04):
    w,h=im.size; s=int(max(w,h)*(1+pad*2))
    c=Image.new('RGBA',(s,s),(0,0,0,0)); c.paste(im,((s-w)//2,(s-h)//2),im); return c
def upscale(im, target):
    s=max(im.size)
    return im.resize((round(im.size[0]*target/s),round(im.size[1]*target/s)),Image.LANCZOS) if s<target else im
sheet=Image.open('../images/3.webp').convert('RGB')
from PIL import ImageDraw
errsheet=sheet.copy(); ImageDraw.Draw(errsheet).rectangle((258,222,312,305),fill=(255,255,255))
thsheet=sheet.copy(); ImageDraw.Draw(thsheet).rectangle((256,222,312,305),fill=(255,255,255))
crops={
 'anita_default': (6,180,162,333),
 'anita_happy':   (6,6,162,140),
 'anita_wave':    (6,335,170,496),
 'anita_question':(166,180,312,333),
 }
os.makedirs(OUT+'/anita_ai',exist_ok=True); os.makedirs(OUT+'/branding',exist_ok=True)
for name,box in crops.items():
    im=knockout(sheet.crop(box)); im=upscale(pad_square(im),512); im.save(f'{OUT}/anita_ai/{name}.png')
for name,(sh,box) in {'anita_thinking':(thsheet,(166,184,262,333)),'anita_error':(errsheet,(166,180,312,333))}.items():
    im=knockout(sh.crop(box)); upscale(pad_square(im),512).save(f'{OUT}/anita_ai/{name}.png')
# icon: head crop of default sticker
head=knockout(sheet.crop(tuple(int(v) for v in sys.argv[2].split(','))))
upscale(pad_square(head,0.02),512).save(f'{OUT}/anita_ai/anita_icon.png')
logo=Image.open('../images/1.jpg').convert('RGB')
lg=knockout(logo.crop((150,40,960,872)),thr=238)
lg.save(f'{OUT}/branding/bagsakani_logo.png')
print('ok', lg.size)
