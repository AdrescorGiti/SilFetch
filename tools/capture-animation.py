#!/usr/bin/env python3
"""Capture actual CLI frames from controlling PTYs into a GIF. Optional developer tool; needs Pillow."""
import argparse
from functools import lru_cache
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"tests"))
from animated_logos import Terminal, HOME, LEAVE

CSI = re.compile(r'\x1b\[([0-?]*)([ -/]*)([@-~])')
PALETTE = [(32,36,44),(224,108,117),(110,191,130),(232,183,116),(114,156,214),(184,140,207),(99,199,204),(202,209,218),
           (100,107,121),(255,128,138),(141,225,164),(249,213,159),(151,188,245),(220,168,241),(145,230,234),(245,247,250)]
BG=(15,18,23); INK=(211,217,226)
CW,CH = 9,17
WIDTH,HEIGHT = 96,20
PAD=14; HEADER=38

class VT:
    """Only the CSI subset emitted by SilFetch for these specific invocations."""
    def __init__(self):
        self.grid={}
        self.x=self.y=0
        self.fg=INK
        self.bold=False

    def feed(self, raw):
        text=raw.decode("utf-8")
        i=0
        while i<len(text):
            if text[i]=="\x1b":
                m=CSI.match(text,i)
                if not m:
                    raise ValueError("Unknown escape in captured output: "+repr(text[i:i+16]))
                vals=m[1];cmd=m[3];i=m.end()
                if cmd=="H":
                    a=[int(s or 1)-1 for s in vals.split(";")] if vals else [0,0]
                    self.y=a[0];self.x=a[1] if len(a)>1 else 0
                elif cmd=="J" and vals=="2":
                    self.grid.clear()
                elif cmd=="m":
                    nums=[int(s or 0) for s in vals.split(";")]; j=0
                    while j<len(nums):
                        n=nums[j];j+=1
                        if n==0:self.fg=INK;self.bold=False
                        elif n==1:self.bold=True
                        elif n==22:self.bold=False
                        elif 30<=n<=37:self.fg=PALETTE[n-30+8*int(self.bold)]
                        elif 90<=n<=97:self.fg=PALETTE[n-90+8]
                        elif n==39:self.fg=INK
                        elif n==38 and nums[j:j+1]==[2]:
                            self.fg=tuple(nums[j+1:j+4]);j+=4
                        else:raise ValueError("unsupported SGR "+str(nums))
                elif cmd not in "hl":raise ValueError("unsupported CSI "+repr(m[0]))
            else:
                ch=text[i];i+=1
                if ch=="\n":self.y+=1
                elif ch=="\r":self.x=0
                else:
                    if 0<=self.y<HEIGHT and 0<=self.x<WIDTH:
                        if ch==" ": self.grid.pop((self.x,self.y),None)
                        else: self.grid[(self.x,self.y)]=(ch,self.fg)
                    self.x+=1

def capture(binary, name, env):
    terminal=Terminal(binary,["-l",name,"-s","OS:Kernel:CPU:Memory"],env,(HEIGHT,WIDTH))
    try:
        raw=terminal.read(3.25)
        os.write(terminal.master,b"q")
        tail=terminal.read(2)
        if terminal.proc.poll()!=0 or LEAVE not in tail:raise RuntimeError("TTY did not exit normally")
    finally:terminal.close()
    frames=raw.split(HOME)
    if len(frames)<30:raise RuntimeError("too few complete fetch frames")
    return frames

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin",type=Path,default=ROOT/"build/silfetch")
    parser.add_argument("--font",type=Path,help="Braille-capable monospaced font (default: fontconfig lookup)")
    parser.add_argument("--out",type=Path,required=True)
    args=parser.parse_args();binary=str(args.bin.resolve())
    if args.font is None:
        args.font=Path(subprocess.check_output(["fc-match","-f","%{file}","monospace:charset=2801"],text=True))
    f=ImageFont.truetype(str(args.font),14)
    if bytes(f.getmask("⠁")) == bytes(f.getmask("⣿")):
        raise ValueError(f"Font {args.font} does not render distinct Braille cells; pick --font")
    header_font=ImageFont.truetype(str(args.font),15)
    @lru_cache(maxsize=8192)
    def glyph(ch,color):
        tile=Image.new("RGB",(CW,CH),BG)
        ImageDraw.Draw(tile).text((0,0),ch,font=f,fill=color)
        return tile
    images=[]
    names=("CachyOS","OpenAI","Windows 10")
    with tempfile.TemporaryDirectory() as home:
        env={**os.environ,"HOME":home,"XDG_CONFIG_HOME":home,"TERM":"xterm-256color","LC_ALL":"C.UTF-8"}
        env.pop("NO_COLOR",None)
        for name in names:
            parts=capture(binary,name,env)
            vt=VT();vt.feed(parts[0])
            template=Image.new("RGB",(WIDTH*CW+2*PAD,HEIGHT*CH+HEADER+2*PAD),BG)
            header=ImageDraw.Draw(template)
            header.text((PAD,9),f'$ silfetch --logo "{name}" -s OS:Kernel:CPU:Memory',font=header_font,fill=(156,188,187))
            header.line((PAD,HEADER-3,template.width-PAD,HEADER-3),fill=(50,60,70))
            for j,frame in enumerate(parts[1:-1]):
                vt.feed(HOME+frame)
                if j%2: continue
                image=template.copy()
                for (x,y),(ch,color) in vt.grid.items():
                    image.paste(glyph(ch,color),(PAD+x*CW,HEADER+PAD+y*CH))
                images.append(image.quantize(colors=224,method=Image.Quantize.FASTOCTREE,
                                             dither=Image.Dither.NONE))
    if not images:raise RuntimeError("no frames")
    args.out.parent.mkdir(parents=True,exist_ok=True)
    images[0].save(args.out,save_all=True,append_images=images[1:],duration=80,loop=0,disposal=1,optimize=False)
    print(f"{args.out}: {len(images)} actual VT samples, {images[0].size}, {args.out.stat().st_size} bytes")

if __name__=="__main__":main()
