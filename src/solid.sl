// Original terminal artwork -> coloured occupancy grid -> solid extruded volume.
// Coordinates are in Braille dots (2 x 4 per terminal cell). The viewing rays
// traverse the extruded grid in depth order, including silhouettes and holes.
// Linux x86_64; only the trusted, compiled-in artwork enters this module.
import std;
import core;
extern "C" fn wcwidth(code:i32)->i32;
struct Grid {cells:u64,stride:i32,w:i32,h:i32,bytes:u64}
struct Camera {ox:f64,oy:f64,oz:f64,dx:f64,dy:f64,dz:f64,rx:f64,rz:f64,vx:f64,vy:f64,vz:f64,scale:f64,dist:f64,depth:f64,front:i32,side:i32,top:i32}
fn max(a:i32,b:i32)->i32 {if a>b{return a;}return b;}
fn min(a:i32,b:i32)->i32 {if a<b{return a;}return b;}
fn lo(a:f64,b:f64)->f64 {if a<b{return a;}return b;}
fn hi(a:f64,b:f64)->f64 {if a>b{return a;}return b;}
fn absf(a:f64)->f64 {if a<0.0{return -a;}return a;}
fn rgb(r:i32,g:i32,b:i32)->i32 {return (r*256+g)*256+b;}
fn cube(v:i32)->i32{if v==0{return 0;}return 55+v*40;}
fn indexed(k:i32)->i32 {
  if k>=232 {let v=8+(k-232)*10;return rgb(v,v,v);}
  if k>=16 {let v=k-16;return rgb(cube(v/36),cube((v/6)%6),cube(v%6));}
  if k==0{return 0x292b30;}if k==1{return 0xcd4042;}if k==2{return 0x38ac63;}
  if k==3{return 0xcfa842;}if k==4{return 0x427bd8;}if k==5{return 0xb658b2;}
  if k==6{return 0x329fac;}if k==7{return 0xc6cbd0;}if k==8{return 0x646974;}
  if k==9{return 0xff6369;}if k==10{return 0x63df82;}if k==11{return 0xffdc65;}
  if k==12{return 0x629bff;}if k==13{return 0xec8ced;}if k==14{return 0x69dfe8;}return 0xf1f3f5;
}
fn shade(col:i32,light:i32)->i32 {
  // Slight ambient lift keeps black foreground objects visible against black terminals.
  return rgb(min(255,4+(col/65536)*light/256),min(255,4+((col/256)%256)*light/256),min(255,4+(col%256)*light/256));
}
fn dots(dx:i32,dy:i32)->i32 {if dy==3{if dx==0{return 64;}return 128;}let mut b:i32=1;if dx==1{b=8;}if dy==1{return b*2;}if dy==2{return b*4;}return b;}
fn ink(cp:i32,dx:i32,dy:i32)->bool {
  if cp==32 || cp==160 || cp==0x2800{return false;}
  if cp>0x2800 && cp<=0x28ff{return ((cp-0x2800)&dots(dx,dy))!=0;}
  if cp==0x2580{return dy<2;}if cp>=0x2581 && cp<=0x2588{return dy>=4-(cp-0x2580+1)/2;}
  if cp>=0x2589 && cp<=0x258f{return dx==0 || cp<=0x258b;}
  if cp==0x2590{return dx==1;}if cp==0x2594{return dy==0;}if cp==0x2595{return dx==1;}
  if cp>=0x2596 && cp<=0x259f{
    let mut mask=4;if cp==0x2597{mask=8;}else if cp==0x2598{mask=1;}else if cp==0x2599{mask=13;}
    else if cp==0x259a{mask=9;}else if cp==0x259b{mask=7;}else if cp==0x259c{mask=11;}else if cp==0x259d{mask=2;}
    else if cp==0x259e{mask=6;}else if cp==0x259f{mask=14;}
    let mut bit:i32=1;if dx==1{bit=2;}if dy>=2{bit=bit*4;}return (bit&mask)!=0;
  }
  if cp==46 || cp==44{return dy>=2 && dx==0;}if cp==39 || cp==96{return dy<2 && dx==0;}
  if cp==58{return dx==0 && (dy==1 || dy==3);}if cp==95{return dy==3;}
  if cp==45 || cp==0x2500 || cp==0x2501{return dy==2;}if cp==124 || cp==0x2502{return dx==0;}
  if cp==47{return dx==1 || dy>=2;}if cp==92{return dx==0 || dy>=2;}
  return cp>32;
}
fn weight(cp:i32)->i32 {
  if cp==0x2591{return 105;}if cp==0x2592{return 165;}if cp==0x2593{return 212;}
  if cp==43 || cp==61{return 215;}if cp==111 || cp==42{return 226;}return 256;
}
fn dispose(g:Grid)->i32 {unsafe{if g.cells!=0{std::free_bytes(g.cells as *mut u8,g.bytes);}}return 0;}
fn empty()->Grid{return Grid{cells:0,stride:0,w:0,h:0,bytes:0};}
fn make(art:str,width:i32)->Grid {
  let n=core::len(art);let mut rows:i32=1;
  for i in 0..n {if core::byte_at(art,i)==10{rows+=1;}}
  // Cap inputs before doing any arithmetic; catalogue max is 81 x 29 cells.
  if width<1 || width>256 || rows>128{return empty();}
  let stride=width*2;let bytes=(stride*rows*4*4) as u64;
  let mut mem:u64=0;unsafe{mem=std::alloc_bytes(bytes) as u64;}if mem==0{return empty();}
  for j in 0..(bytes/4){unsafe{*((mem+j*4) as *mut i32)=0;}}
  let mut x:i32=0;let mut y:i32=0;let mut i:u64=0;let mut fg:i32=0xe1e5eb;let mut bg:i32= -1;let mut bold=false;
  let mut minx=stride;let mut miny=rows*4;let mut maxx:i32= -1;let mut maxy:i32= -1;
  while i<n {
    let b=core::byte_at(art,i);i+=1;
    if b==10{x=0;y+=4;continue;}
    if b==27 && i<n && core::byte_at(art,i)==91{
      i+=1;let mut idx:i32=0;let mut val:i32=0;let mut mode:i32=0;let mut kind:i32=0;
      let mut red:i32=0;let mut green:i32=0;
      while i<n {
        let c=core::byte_at(art,i);i+=1;
        if c>=48 && c<=57{val=val*10+(c as i32)-48;continue;}
        if c!=59 && c!=109 && c!=58{break;}
        if idx==0{mode=val;
          if mode==0 {fg=0xe1e5eb;bg= -1;bold=false;}else if mode==1{bold=true;}
          else if mode>=30 && mode<=37 {let mut k=mode-30;if bold{k+=8;}fg=indexed(k);}
          else if mode>=90 && mode<=97 {fg=indexed(mode-90+8);}
          else if mode==39{fg=0xe1e5eb;}else if mode>=40 && mode<=47{bg=indexed(mode-40);}else if mode==49{bg= -1;}
        }else if mode==38 || mode==48 {
          let mut paint:i32= -1;
          if idx==1{kind=val;}else if idx==2 && kind==5{paint=indexed(min(255,val));}
          else if idx==2 && kind==2{red=min(255,val);}else if idx==3 && kind==2{green=min(255,val);}
          else if idx==4 && kind==2{paint=rgb(red,green,min(255,val));}
          if paint>=0{if mode==38{fg=paint;}else{bg=paint;}}
        }
        val=0;idx+=1;if c==109{break;}
      }
      continue;
    }
    let mut cp=b as i32;let mut more:i32=0;
    if b>=240{cp=(b&7) as i32;more=3;}else if b>=224{cp=(b&15) as i32;more=2;}else if b>=192{cp=(b&31) as i32;more=1;}
    while more>0 && i<n{cp=cp*64+((core::byte_at(art,i)&63) as i32);i+=1;more-=1;}
    let mut cw:i32=1;if cp>=128{unsafe{cw=wcwidth(cp);}if cw<0{cw=1;}}if cw==0{continue;}
    let span=cw*2;
    let mut dy:i32=0;while dy<4{
      let mut dx:i32=0;while dx<span && x+dx<stride {
        let mut col=bg;if ink(cp,dx/cw,dy){col=fg;if weight(cp)<256{col=shade(col,weight(cp));}}
        if col>=0{
          let px=x+dx;let py=y+dy;
          unsafe{*((mem+((py*stride+px) as u64)*4) as *mut i32)=col+1;}
          minx=min(minx,px);miny=min(miny,py);maxx=max(maxx,px);maxy=max(maxy,py);
        }
        dx+=1;
      }dy+=1;
    }x+=span;
  }
  let w=maxx-minx+1;let h=maxy-miny+1;
  if w<=0 || h<=0{unsafe{std::free_bytes(mem as *mut u8,bytes);}return empty();}
  // Compact empty margins in place; ownership continues to refer to the original allocation.
  for yy in 0..(h as u64){for xx in 0..(w as u64){unsafe{
    *((mem+(yy*(w as u64)+xx)*4) as *mut i32)=*((mem+(((yy+(miny as u64))*(stride as u64))+xx+(minx as u64))*4) as *const i32);
  }}}
  return Grid{cells:mem,stride:w,w:w,h:h,bytes:bytes};
}
// The stable compiler supports integer -> float but deliberately not unchecked
// float -> integer casts. Valid grid coordinates are below 512.
fn index(v:f64)->i32{let mut n:i32=0;let mut bit:i32=512;while bit>0{
  let k=n+bit;if (k as f64)<=v{n=k;}bit=bit/2;
}return n;}
fn camera(g:Grid,sw:i32,sh:i32,sy:f64,cy:f64,sp:f64,cp:f64)->Camera {
  let span=max(g.w,g.h) as f64;let dist=span*3.8;let depth=hi(2.0,span*0.16);
  let nx= -sy*cp;let ny= -sp;let nz=cy*cp;
  let scale=span*1.13/(min(sw,sh) as f64);
  return Camera{ox:(g.w as f64)*0.5+nx*dist,oy:(g.h as f64)*0.5+ny*dist,oz:depth*0.5+nz*dist,
    dx: -nx,dy: -ny,dz: -nz,rx:cy,rz:sy,vx: -sy*sp,vy:cp,vz:cy*sp,
    scale:scale,dist:dist,depth:depth,front:166+index(76.0*absf(nz)),side:112+index(73.0*absf(nx)),top:166+index(38.0*absf(ny))};
}
fn nonzero(d:f64)->f64{if absf(d)>0.0000001{return d;}if d<0.0{return -0.0000001;}return 0.0000001;}
fn ray(g:Grid,c:Camera,u:f64,v:f64)->i32{
  let dx=nonzero(c.dx+(u*c.rx+v*c.vx)/c.dist);
  let dy=nonzero(c.dy+v*c.vy/c.dist);
  let dz=nonzero(c.dz+(u*c.rz+v*c.vz)/c.dist);
  let ax= -c.ox/dx;let bx=((g.w as f64)-c.ox)/dx;
  let ay= -c.oy/dy;let by=((g.h as f64)-c.oy)/dy;
  let az= -c.oz/dz;let bz=(c.depth-c.oz)/dz;
  let tx=lo(ax,bx);let ty=lo(ay,by);let tz=lo(az,bz);
  let mut t=hi(tx,hi(ty,tz))+0.00001;let end=lo(hi(ax,bx),lo(hi(ay,by),hi(az,bz)));
  if t>=end{return 0;}
  let mut x=min(g.w-1,max(0,index(c.ox+t*dx)));let mut y=min(g.h-1,max(0,index(c.oy+t*dy)));
  let mut sx:i32= -1;let mut sy:i32= -1;let mut ex=x;let mut ey=y;if dx>0.0{sx=1;ex+=1;}if dy>0.0{sy=1;ey+=1;}
  let mut nextx=((ex as f64)-c.ox)/dx;let mut nexty=((ey as f64)-c.oy)/dy;
  let stepx=1.0/absf(dx);let stepy=1.0/absf(dy);
  let mut light=c.front;if tx>tz && tx>=ty{light=c.side;}else if ty>tz && ty>tx{light=c.top;}
  // Each iteration crosses a grid boundary and monotonically approaches the exit plane.
  while x>=0 && x<g.w && y>=0 && y<g.h && t<end{
    let mut val:i32=0;unsafe{val=*((g.cells+((y*g.stride+x) as u64)*4) as *const i32);}
    if val>0{return shade(val-1,light)+1;}
    if nextx<nexty{x+=sx;t=nextx;nextx=nextx+stepx;light=c.side;}
    else{y+=sy;t=nexty;nexty=nexty+stepy;light=c.top;}
  }
  return 0;
}
fn draw(g:Grid,pixels:u64,sw:i32,sh:i32,sy:i32,cy:i32,sp:i32,cp:i32)->i32{
  let c=camera(g,sw,sh,(sy as f64)/1024.0,(cy as f64)/1024.0,(sp as f64)/1024.0,(cp as f64)/1024.0);
  let mut y:i32=0;while y<sh{let v=((y as f64)+0.5-(sh as f64)*0.5)*c.scale;
    let mut x:i32=0;while x<sw{let u=((x as f64)+0.5-(sw as f64)*0.5)*c.scale;
      let vcol=ray(g,c,u,v);unsafe{*((pixels+((y*sw+x) as u64)*4) as *mut i32)=vcol;}x+=1;
    }y+=1;
  }return 0;
}
// Kept scalar at the module boundary: all state is owned and released by live()/snapshot().
fn render(cells:u64,w:i32,h:i32,pixels:u64,sw:i32,sh:i32,sy:i32,cy:i32,sp:i32,cp:i32)->i32 {
  return draw(Grid{cells:cells,stride:w,w:w,h:h,bytes:0},pixels,sw,sh,sy,cy,sp,cp);
}
