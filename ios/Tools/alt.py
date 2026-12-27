# Draws the 72 app icons: node alt.js 512 alt; python alt.py ../Keeps/Assets.xcassets
import sys,os,json
from PIL import Image,ImageDraw,ImageFilter
from concurrent.futures import ProcessPoolExecutor
X=sys.argv[1]; N=1024
def heart():
    k=4; s=.42*N/15*k; ox=N*k/2-7.5*s; oy=N*k/2-8.0*s; m=Image.new('L',(N*k,N*k),0); d=ImageDraw.Draw(m)
    for cx in(4.036,10.964): d.ellipse([ox+(cx-4.036)*s,oy+s,ox+(cx+4.036)*s,oy+9.072*s],fill=255)
    d.polygon([(ox+x*s,oy+y*s) for x,y in[(1.182,7.89),(7.146,13.854),(7.5,14),(7.854,13.854),(13.818,7.89),(7.5,2.793)]],fill=255)
    return m.resize((N,N),Image.LANCZOS)
def one(f):
    s,t=f[:-5].split('-'); im=Image.frombytes('RGBA',(512,512),open('alt/'+f,'rb').read()).convert('RGB').resize((N,N),Image.BICUBIC).filter(ImageFilter.GaussianBlur(1.2))
    h=heart(); sh=h.filter(ImageFilter.GaussianBlur(52)).point(lambda v:int(v*.5))
    im.paste((0,0,0),(0,0),sh); im.paste((255,255,255),(0,0),h)
    d=f'{X}/Icon-{s}-{t}.appiconset'; os.makedirs(d,exist_ok=True); im.quantize(256,method=Image.MEDIANCUT,dither=Image.FLOYDSTEINBERG).save(d+'/icon.png',optimize=True)
    json.dump({"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}},open(d+'/Contents.json','w'))
    return os.path.getsize(d+'/icon.png')
if __name__=='__main__':
    fs=sorted(os.listdir('alt'))
    with ProcessPoolExecutor(6) as p: z=list(p.map(one,fs))
    print(len(z),sum(z)/1e6,'MB')
    S='orb halo aurora silk beams petals bokeh horizon'.split();T='Red Orange Gold Green Teal Blue Purple Pink Gray'.split()
    o=Image.new('RGB',(9*160,8*160),'white')
    for i,s in enumerate(S):
        for j,t in enumerate(T): o.paste(Image.open(f'{X}/Icon-{s}-{t}.appiconset/icon.png').convert('RGB').resize((150,150),Image.LANCZOS),(j*160,i*160))
    o.save('altsheet.png')
