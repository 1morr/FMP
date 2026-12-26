import sys,glob
from PIL import Image,ImageDraw
d,out,cols,step=sys.argv[1],sys.argv[2],int(sys.argv[3]),int(sys.argv[4])
pre=sys.argv[5] if len(sys.argv)>5 else ''
fs=[f for f in sorted(glob.glob(d+'/*.jpg')) if pre in f][::step]
w,h=480,270
o=Image.new('RGB',(w*cols,(h+16)*((len(fs)+cols-1)//cols)),'#444')
for i,f in enumerate(fs):
    x,y=(i%cols)*w,(i//cols)*(h+16)
    o.paste(Image.open(f).resize((w,h)),(x,y+16)); ImageDraw.Draw(o).text((x+4,y+2),f.split('/')[-1][:-4],fill='yellow')
o.save(out)
