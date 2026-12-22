// Terminal compositor: raycast extruded catalogue art, or rasterize the two
// intersecting rings of the original standalone hexagram model.
// Linux x86_64: libc terminal size, monotonic clock and synchronous signal wait.
import core;
import std;
extern "C" fn wcwidth(code:i32)->i32;
extern "C" fn write(fd:i32,buf:u64,len:u64)->i64;
extern "C" fn ioctl(fd:i32,request:u64,arg:u64)->i32;
extern "C" fn sigemptyset(set:u64)->i32;
extern "C" fn sigaddset(set:u64,sig:i32)->i32;
extern "C" fn sigprocmask(how:i32,set:u64,old:u64)->i32;
extern "C" fn sigtimedwait(set:u64,info:u64,time:u64)->i32;
extern "C" fn tcgetattr(fd:i32,buf:u64)->i32;
extern "C" fn tcsetattr(fd:i32,action:i32,buf:u64)->i32;
extern "C" fn getpgrp()->i32;
extern "C" fn tcgetpgrp(fd:i32)->i32;
extern "C" fn read(fd:i32,buf:u64,n:u64)->i64;
extern "C" fn clock_gettime(clock:i32,ts:u64)->i32;
struct Layout {cols:i32,rows:i32,x:i32,y:i32,text_x:i32,text_y:i32}
struct Point {x:i32,y:i32,z:i32}
struct Scene {sw:i32,sh:i32,r:i32,sy:i32,cy:i32,sx:i32,cx:i32,buf:u64}
static mut bufout:u64=0;
static mut used:u64=0;
fn min(a:i32,b:i32)->i32 {if a<b {return a;}return b;}
fn max(a:i32,b:i32)->i32 {if a>b {return a;}return b;}
fn abs(a:i32)->i32 {if a<0{return -a;}return a;}
fn pt(x:i32,y:i32,z:i32)->Point {return Point{x:x,y:y,z:z};}
// Bhaskara sine approximation, Q10; argument in binary turns (1024 = 2 pi).
fn sinq(phase:i32)->i32 {
  let p=phase%1024;let t=p%512;let a=t*(512-t);let s=(16384*a)/(1310720-4*a);
  if p>=512 {return -s;}return s;
}
fn project(p:Point,g:Scene)->Point {
  let x=(p.x*g.cy+p.z*g.sy)/1024;
  let z=(p.z*g.cy-p.x*g.sy)/1024;
  let y=(p.y*g.cx-z*g.sx)/1024;
  let depth=(z*g.cx+p.y*g.sx)/1024;
  let dz=5000-depth;
  return pt(g.sw/2+(x*g.r*5)/dz,g.sh/2-(y*g.r*5)/dz,depth+2200);
}
fn edge(a:Point,b:Point,x:i32,y:i32)->i32 {return (b.x-a.x)*(y-a.y)-(b.y-a.y)*(x-a.x);}
fn tri(a:Point,b:Point,c:Point,g:Scene,shade:i32)->i32 {
  let area=edge(a,b,c.x,c.y);if area==0{return 0;}
  let sign=area/abs(area);let ax=max(0,min(a.x,min(b.x,c.x)));let bx=min(g.sw-1,max(a.x,max(b.x,c.x)));
  let ay=max(0,min(a.y,min(b.y,c.y)));let by=min(g.sh-1,max(a.y,max(b.y,c.y)));
  let mut y=ay;while y<=by {
    let mut x=ax;while x<=bx {
      let u=edge(b,c,x,y)*sign;let v=edge(c,a,x,y)*sign;let w=edge(a,b,x,y)*sign;
      if u>=0 && v>=0 && w>=0 {
        let d=(u*a.z+v*b.z+w*c.z)/abs(area);
        let i=g.buf+(((y*g.sw+x) as u64)*4);
        unsafe {if d*8+shade>*(i as *const i32){*(i as *mut i32)=d*8+shade;}}
      }
      x+=1;
    }y+=1;
  }return 0;
}
fn quad(a:Point,b:Point,c:Point,d:Point,g:Scene,shade:i32)->i32 {
  tri(a,b,c,g,shade);tri(a,c,d,g,shade);return 0;
}
fn vertex(k:i32,rad:i32,orient:i32,z:i32,g:Scene)->Point {
  let mut x:i32=0;let mut y=rad;
  if k!=0 {y= -rad/2;x=866*rad/1000;if k==2{x= -x;}}
  return project(pt(x*orient,y*orient,z),g);
}
fn ring(orient:i32,g:Scene)->i32 {
  let front=orient*42+41;let back=orient*42-41;let mut k:i32=0;
  let face=3+abs(g.cy)/500;
  while k<3 {
    let n=(k+1)%3;
    let a=vertex(k,1000,orient,front,g);let b=vertex(n,1000,orient,front,g);
    let c=vertex(n,735,orient,front,g);let d=vertex(k,735,orient,front,g);
    let e=vertex(k,1000,orient,back,g);let f=vertex(n,1000,orient,back,g);
    let h=vertex(n,735,orient,back,g);let j=vertex(k,735,orient,back,g);
    quad(a,b,c,d,g,face);quad(e,f,h,j,g,face);quad(a,b,f,e,g,2+(k%2));quad(d,c,h,j,g,1+(k%2));k+=1;
  }return 0;
}
fn ch(b:u8)->i32 {unsafe {if used<131072 { *((bufout+used) as *mut u8)=b;used+=1; }}return 0;}
fn s(t:str)->i32 {for i in 0..core::len(t){ch(core::byte_at(t,i));}return 0;}
fn esc(t:str)->i32 {ch(27);ch(91);s(t);return 0;}
fn num(k:i32)->i32 {if k>=10 {num(k/10);}ch(48+((k%10) as u8));return 0;}
fn move(y:i32,x:i32)->i32 {ch(27);ch(91);num(y);ch(59);num(x);ch(72);return 0;}
fn send()->bool {unsafe {let mut sent:u64=0;while sent<used {let n=write(1,bufout+sent,used-sent);if n<=0 {used=0;return false;}sent+=n as u64;}used=0;}return true;}
fn tint(n:i32)->i32 {
  if n==1 {esc("38;2;32;66;156m");}else if n==2 {esc("38;2;37;83;177m");}
  else if n==3 {esc("38;2;41;98;203m");}else if n==4 {esc("38;2;51;112;225m");}
  else {esc("38;2;67;132;243m");}return 0;
}
fn dots(dx:i32,dy:i32)->i32 {
  if dy==3 {if dx==0 {return 64;}return 128;}
  let mut b:i32=1;if dx!=0 {b=8;}if dy==1{return b*2;}if dy==2{return b*4;}return b;
}
fn layout(w:i32,h:i32,summary:bool)->Layout {
  let mut cols=min(64,max(1,w-2));let mut rows=min(29,max(1,h-2));
  let mut x=1+(w-cols)/2;let mut y=1+(h-rows)/2;
  let mut tx:i32=0;let mut ty:i32=1;
  if summary {
    if w>=30 {
      cols=min(32,max(8,w/3));rows=min(18,min(h-1,(cols+1)/2+1));x=1;y=1;
      tx=cols+4;
    } else {
      // Put the same summary under the star if there is no useful right column.
      cols=min(24,w-1);rows=min(8,max(1,h/3));x=1+(w-cols)/2;y=1;
      tx=1;ty=rows+1;if h<=2 {rows=0;ty=1;}
    }
  }
  if w<2 || h<2 {rows=0;tx=0;}
  return Layout{cols:cols,rows:rows,x:x,y:y,text_x:tx,text_y:ty};
}
fn byte(p:u64)->u8 {unsafe{return *(p as *const u8);}}
fn emit_line(p:u64,end:u64,budget:i32,color:bool)->i32 {
  let mut i=p;let mut space=budget;
  while i<end {
    let k=byte(i);
    if k==27 && i+1<end && byte(i+1)==91 {
      let a=i;i+=2;
      while i<end && ((byte(i)>=48 && byte(i)<=57)||byte(i)==59) {i+=1;}
      if i<end && byte(i)==109 {i+=1;if color {for j in a..i {ch(byte(j));}}}
    }else {
      let mut len:u64=1;let mut cp=k as i32;
      if k>=240 && k<=244 {len=4;cp=(k&7) as i32;}
      else if k>=224 && k<=239 {len=3;cp=(k&15) as i32;}
      else if k>=194 && k<=223 {len=2;cp=(k&31) as i32;}
      else if k>=128 {cp=63;}
      let mut j:u64=1;while j<len {
        if i+j>=end || (byte(i+j)&192)!=128 {cp=63;len=1;break;}
        cp=cp*64+((byte(i+j)&63) as i32);j+=1;
      }
      if (len==2 && cp<128) || (len==3 && cp<2048) || (len==4 && cp<65536) || (cp>=55296 && cp<=57343) || cp>1114111 || (cp>=127 && cp<160) {cp=63;len=1;}
      let mut columns:i32=0;
      if cp>=32 {unsafe {columns=wcwidth(cp);}if columns<0 {columns=1;}}
      if columns>space {break;}
      if columns>0 || (cp>=32 && space<budget) {
        if cp==63 && k!=63 {ch(63);}else {for off in 0..len {ch(byte(i+off));}}
      }
      space-=columns;i+=len;
    }
  }
  if color {esc("0m");}
  return 0;
}
fn summary(g:Layout,w:i32,h:i32,snap:u64,n:u64,color:bool)->bool {
  if g.text_x<1 || n==0 {return true;}
  let mut y=g.text_y;let mut start:u64=0;
  while start<n && y<h {
    let mut end=start;while end<n && byte(snap+end)!=10 {end+=1;}
    move(y,g.text_x);emit_line(snap+start,snap+end,w-g.text_x,color);
    unsafe {if used>65536 && !send(){return false;}}
    start=end+1;y+=1;
  }
  return true;
}
fn print_rgb(v:i32)->i32 {
  esc("38;2;");num(v/65536);ch(59);num((v/256)%256);ch(59);num(v%256);ch(109);return 0;
}
fn frame(box:Layout,phase:i32,buf:u64,color:bool,cells:u64,gw:i32,gh:i32,positioned:bool)->i32 {
  if positioned{esc("H");}if box.rows==0 {return 0;}
  let cols=box.cols;let rows=box.rows;
  let sw=cols*2;let sh=rows*4;
  let mut i:i32=0;while i<sw*sh {unsafe{*((buf+(i as u64)*4) as *mut i32)=0;}i+=1;}
  let tilt=17+(sinq(phase/2)*23)/1024;
  let g=Scene{sw:sw,sh:sh,r:max(1,min(sw,sh)*44/100),sy:sinq(phase),cy:sinq(phase+256),sx:sinq(tilt+1024),cx:sinq(tilt+1280),buf:buf};
  if cells==0{ring(-1,g);ring(1,g);}else{crate::solid::render(cells,gw,gh,buf,sw,sh,g.sy,g.cy,g.sx,g.cx);}
  let mut y:i32=0;let mut last:i32=0;
  while y<rows {
    if positioned{move(box.y+y,box.x);}let mut x:i32=0;
    while x<cols {
      let mut m:i32=0;let mut shsum:i32=0;let mut rs:i32=0;let mut gs:i32=0;let mut bs:i32=0;let mut hits:i32=0;let mut dy:i32=0;
      while dy<4 {let mut dx:i32=0;while dx<2 {
        let idx=((y*4+dy)*sw+x*2+dx) as u64;
        unsafe {let val=*((buf+idx*4) as *const i32);if val>0{m+=dots(dx,dy);if cells==0{shsum+=val%8;}else{let rgb=val-1;rs+=rgb/65536;gs+=(rgb/256)%256;bs+=rgb%256;}hits+=1;}}
        dx+=1;
      }dy+=1;}
      if m==0 {ch(32);}else {
        if color{
          let mut value=(shsum+hits/2)/hits;if cells!=0{value=((rs/hits)*256+gs/hits)*256+bs/hits;}
          if value!=last{if cells==0{tint(value);}else{print_rgb(value);}last=value;}
        }
        ch(226);ch((160+m/64) as u8);ch((128+m%64) as u8);
      }x+=1;
    }if !positioned{ch(10);}y+=1;
  }
  if color {esc("0m");}return 0;
}
fn millis(ts:u64)->i64 {unsafe {if clock_gettime(1,ts)!=0 {return 0;}return *(ts as *const i64)*1000+*((ts+8) as *const i64)/1000000;}}
fn snapshot(color:bool,art:str,aw:i32,star:bool,degrees:i32)->i32 {
  let grid=crate::solid::make(art,aw);if grid.cells==0{return 1;}
  let bytes:u64=131072+128*116*4;
  unsafe{
    let arena=std::alloc_bytes(bytes) as u64;if arena==0{crate::solid::dispose(grid);return 1;}
    bufout=arena;used=0;let box=Layout{cols:40,rows:20,x:1,y:1,text_x:0,text_y:0};
    let mut cells=grid.cells;if star{cells=0;}
    frame(box,(degrees*1024)/360,arena+131072,color,cells,grid.w,grid.h,false);
    let ok=send();std::free_bytes(arena as *mut u8,bytes);crate::solid::dispose(grid);
    if !ok{return 1;}return 0;
  }
}
fn live(color:bool,snap:u64,n:u64,art:str,aw:i32,star:bool)->i32 {
  unsafe {
    // Never steal keyboard input from another foreground process group.
    if tcgetpgrp(0)!=getpgrp(){return 1;}
    let grid=crate::solid::make(art,aw);if grid.cells==0{return 1;}
    let mut cells=grid.cells;if star{cells=0;}
    let bytes:u64=131072+128*116*4+512;
    let arena=std::alloc_bytes(bytes) as u64;if arena==0{crate::solid::dispose(grid);return 1;}
    bufout=arena;used=0;
    let pix=arena+131072;let mask=pix+128*116*4;let old=mask+128;let ts=old+128;let pause=ts+16;let ws=pause+16;
    sigemptyset(mask);sigaddset(mask,1);sigaddset(mask,2);sigaddset(mask,3);sigaddset(mask,15);sigaddset(mask,20);
    if sigprocmask(0,mask,old)!=0 {std::free_bytes(arena as *mut u8,bytes);crate::solid::dispose(grid);return 1;}
    // Linux x86_64/glibc termios: c_lflag at +12, c_cc at +17, struct size 60.
    let saved=ws+8;let keys=saved+64;let input=keys+64;
    if tcgetattr(0,saved)!=0{sigprocmask(2,old,0);std::free_bytes(arena as *mut u8,bytes);crate::solid::dispose(grid);return 1;}
    for j in 0..60{*((keys+j) as *mut u8)=*((saved+j) as *const u8);}
    *((keys+12) as *mut u32)=*((keys+12) as *const u32)&0xffffffb5;
    *((keys+17+5) as *mut u8)=0;*((keys+17+6) as *mut u8)=0;
    if tcsetattr(0,0,keys)!=0{sigprocmask(2,old,0);std::free_bytes(arena as *mut u8,bytes);crate::solid::dispose(grid);return 1;}
    // Synchronous waiting avoids performing any non-signal-safe cleanup in a handler.
    esc("?1049h");esc("?25l");
    let start=millis(ts);let mut width:i32=0;let mut height:i32=0;let mut rc:i32=0;
    while true {
      let mut w:i32=80;let mut h:i32=24;
      if ioctl(1,21523,ws)==0 {let th=*(ws as *const u16) as i32;let tw=*((ws+2) as *const u16) as i32;if th>0 {h=th;}if tw>0 {w=tw;}}
      let box=layout(w,h,n>0);
      if w!=width || h!=height {
        esc("2J");width=w;height=h;
        if !summary(box,w,h,snap,n,color){rc=1;break;}
        if w>=16 && h>=6{move(h,1+(w-13)/2);s("q/Enter: exit");}
      }
      let begin=millis(ts);let elapsed=begin-start;
      frame(box,((elapsed%12000)*1024/6000) as i32,pix,color,cells,grid.w,grid.h,true);
      if !send(){rc=1;break;}
      // VMIN=VTIME=0: a poll without requiring Return; consume only one byte.
      let got=read(0,input,1);
      if got==1{let key=byte(input);if key==113 || key==81 || key==13 || key==10{break;}}
      let took=millis(ts)-begin;let mut delay:i64=40-took;if delay<1 {delay=1;}if delay>40 {delay=40;}
      *(pause as *mut i64)=0;*((pause+8) as *mut i64)=delay*1000000;
      let sig=sigtimedwait(mask,0,pause);if sig>0 {rc=128+sig;break;}
    }
    esc("0m");esc("?25h");esc("?1049l");send();tcsetattr(0,0,saved);sigprocmask(2,old,0);
    std::free_bytes(arena as *mut u8,bytes);crate::solid::dispose(grid);return rc;
  }
}
