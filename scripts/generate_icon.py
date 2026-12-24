"""Reproducible original app icon artwork. Run only to update the committed RGB PNG."""
from PIL import Image,ImageDraw
from pathlib import Path
import math
ROOT=Path(__file__).resolve().parents[1]
S=2048
im=Image.new("RGB",(S,S))
pix=im.load()
for y in range(S):
    for x in range(S):
        # Dark authoritative backdrop with subtle teal glow from upper right.
        v=max(0,1-math.hypot((x-S*.68)/(S*.92),(y-S*.25)/(S*.92)))
        pix[x,y]=(int(10+13*v),int(26+36*v),int(36+41*v))
d=ImageDraw.Draw(im)
def ellipse(box,fill,outline=None,width=1):d.ellipse(tuple(round(v*S/1024) for v in box),fill=fill,outline=outline,width=round(width*S/1024))
def line(points,fill,width):d.line([(round(x*S/1024),round(y*S/1024)) for x,y in points],fill=fill,width=round(width*S/1024),joint="curve")
# Rear spool flange and layered winding, original simplified perspective.
ellipse((302,188,836,722),(12,44,55),(36,214,197),22)
ellipse((318,204,820,706),(31,159,153),(102,222,210),9)
# Filament barrel has dark teal body and distinct curved winding lines.
d.polygon([(round(x*S/1024),round(y*S/1024)) for x,y in [(442,208),(737,285),(744,651),(472,788),(252,634),(249,381)]],fill=(20,121,125))
for a in range(7):
    x=291+a*35
    line([(x,334-a*6),(x+206,258+a*8)],(69,191,180),9)
    line([(x+18,698-a*12),(x+221,628-a*5)],(13,86,96),7)
# Front ivory flange with ring, dark core, three round spoke cutouts.
ellipse((168,286,716,834),(235,250,247),(124,220,210),13)
ellipse((191,309,693,811),(245,255,253),(17,63,72),8)
ellipse((245,363,639,757),(40,177,166),(12,84,89),15)
# Three solid winding-spoke apertures in a recognizable hub.
for angle in (30,150,270):
    a=math.radians(angle)
    cx=442+143*math.cos(a); cy=560+143*math.sin(a)
    ellipse((cx-48,cy-48,cx+48,cy+48),(13,58,68),(103,224,210),5)
ellipse((367,485,517,635),(15,47,60),(239,254,250),16)
ellipse((392,510,492,610),(10,32,43),(83,210,195),9)
# Short loose filament strand, below flange, intentional clean silhouette.
line([(643,701),(701,747),(766,766),(823,736)],(62,222,202),15)
ellipse((815,728,831,744),(62,222,202))
out=ROOT/"App"/"Assets.xcassets"/"AppIcon.appiconset"/"AppIcon.png"
out.parent.mkdir(parents=True,exist_ok=True)
im.resize((1024,1024),Image.Resampling.LANCZOS).save(out,optimize=True)
print("ICON_GENERATED",out)
