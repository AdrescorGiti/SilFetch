// SilFetch: a native Linux system summary written in Silbón.
// All addresses passed to collectors refer to bounded, process-owned buffers.
import core;
import std;
mod logos;
mod star3d;
mod solid;
mod config;
mod system;
mod hardware;
mod desktop;

extern "C" fn write(fd:i32, buf:u64, len:u64)->i64;
extern "C" fn isatty(fd:i32)->i32;
extern "C" fn getpgrp()->i32;
extern "C" fn tcgetpgrp(fd:i32)->i32;
extern "C" fn getenv(key:*const u8)->*mut u8;
extern "C" fn open(path:u64, flags:i32)->i32;
extern "C" fn read(fd:i32, buf:u64, n:u64)->i64;
extern "C" fn close(fd:i32)->i32;
extern "C" fn wcwidth(code:i32)->i32;
extern "C" fn setlocale(category:i32,name:u64)->u64;

static mut output:u64 = 0;
static mut filled:u64 = 0;
static mut sink:i32 = 1;
static mut failed:bool = false;
// Snapshot the ordinary no-logo summary once for animation (1024 modules,
// each value up to 8191 bytes, plus a bounded 256 KiB profile).
static mut capture:u64 = 0;
static mut captured:u64 = 0;

fn byte(p:u64)->u8 { unsafe { return *(p as *const u8); } }
fn store(p:u64,b:u8)->i32 { unsafe { *(p as *mut u8)=b; } return 0; }
fn reserve(n:u64)->u64 { unsafe { return std::alloc_bytes(n) as u64; } }
fn copystr(p:u64,s:str)->u64 {
  let n=core::len(s); for i in 0..n {store(p+i,core::byte_at(s,i));}
  store(p+n,0); return n;
}
fn lower(c:u8)->u8 { if c>=65 && c<=90 {return c+32;} return c; }
fn same(p:u64,n:u64,s:str)->bool {
  if n!=core::len(s) {return false;}
  for i in 0..n {if lower(byte(p+i))!=lower(core::byte_at(s,i)) {return false;}}
  return true;
}
fn tokenlen(p:u64,cap:u64)->u64 {
  let mut n:u64=0; while n<cap && byte(p+n)!=0 {n+=1;}return n;
}
fn flush()->i32 {
  unsafe {
    let mut at:u64=0;
    while at<filled && !failed {
      let r=write(sink,output+at,filled-at);
      if r<=0 { failed=true; } else {at+=r as u64;}
    }
    filled=0;
  }
  return 0;
}
fn put(b:u8)->i32 {
  unsafe {
    if capture!=0 {if captured<10485760 {store(capture+captured,b);captured+=1;}return 0;}
    if filled>=65536 {flush();} store(output+filled,b); filled+=1;
  }
  return 0;
}
fn puts(s:str)->i32 {for i in 0..core::len(s) {put(core::byte_at(s,i));}return 0;}
fn unsigned(n:u64)->i32 {if n>=10 {unsigned(n/10);} put(48+((n%10) as u8)); return 0;}
fn err(s:str)->i32 {flush(); unsafe {sink=2;} puts("SilFetch: ");puts(s);put(10);flush();return 2;}
fn errarg(s:str,p:u64,n:u64)->i32 {
  flush(); unsafe {sink=2;} puts("SilFetch: ");puts(s);puts(": ");
  let mut i:u64=0;while i<n && i<160 {let b=byte(p+i);if b>=32 && b!=127 {put(b);} i+=1;}
  put(10);flush();return 2;
}
fn csi(s:str)->i32 {put(27);put(91);puts(s);return 0;}
fn booltrue(p:u64,n:u64)->bool {return same(p,n,"true") || same(p,n,"1") || same(p,n,"yes");}
fn boolfalse(p:u64,n:u64)->bool {return same(p,n,"false") || same(p,n,"0") || same(p,n,"no");}
fn space(n:u64)->i32 {for i in 0..n {put(32);}return 0;}
fn label(id:i32)->str {
  if id==0 {return "Title";} if id==1 {return "OS";} if id==2 {return "Host";}
  if id==3 {return "Kernel";} if id==4 {return "Uptime";} if id==5 {return "Packages";}
  if id==6 {return "Shell";} if id==7 {return "Terminal";} if id==8 {return "Display";}
  if id==9 {return "DE";} if id==10 {return "WM";} if id==11 {return "Theme";}
  if id==12 {return "Locale";} if id==13 {return "CPU";} if id==14 {return "GPU";}
  if id==15 {return "Memory";} if id==16 {return "Swap";} if id==17 {return "Disk";}
  if id==18 {return "Battery";} if id==19 {return "WMTheme";} if id==20 {return "Icons";}
  if id==21 {return "Font";} if id==22 {return "Cursor";} if id==23 {return "TerminalFont";}
  if id==24 {return "PowerAdapter";} if id==25 {return "Separator";} if id==26 {return "Break";}
  if id==27 {return "Colors";} if id==28 {return "Board";} if id==29 {return "BIOS";}
  if id==30 {return "Loadavg";} if id==31 {return "CPUCache";} if id==32 {return "Chassis";}
  if id==33 {return "Brightness";} if id==34 {return "Custom";} return "";
}
fn findmod(p:u64,n:u64)->i32 {
  for i in 0..35 {if same(p,n,label(i as i32)) {return i as i32;}}
  if same(p,n,"RAM") {return 15;} if same(p,n,"DesktopEnvironment") {return 9;}
  if same(p,n,"WindowManager") {return 10;} return -1;
}
fn help()->i32 {
  puts("SilFetch 0.2.0 | system information in Silbón\n\n");
  puts("Usage: silfetch [options]\n\n");
  puts("  -l, --logo NAME        Built-in logo or alias ('auto' or 'none')\n");
  puts("      --logo-only        Show the selected logo without system data\n");
  puts("      --star-3d          Show the rotating blue Star of David beside system info\n");
  puts("      --animate          Rotate any logo (interactive default; q or Enter to exit)\n      --static           Original still logo; returns immediately\n      --frame-3d DEG     Print a single 3D logo frame (0-359 degrees)\n");
  puts("      --list-ai-logos    List only AI lab names\n");
  puts("      --list-logos       List every built-in logo and its aliases\n");
  puts("      --list-logos-raw   One canonical logo name per line\n");
  puts("      --print-logos      Print every built-in logo\n");
  puts("  -c, --config PATH      Local JSONC: built-in logo, modules, static key/format\n");
  puts("                         No shell commands, URLs, or automatic config loading\n");
  puts("  -s, --structure LIST   Colon-separated module names, in display order\n");
  puts("      --list-modules     Show supported module names\n");
  puts("      --format MODE      text or json (array of type/result strings)\n");
  puts("      --pipe [BOOL]      Disable terminal colors (auto if redirected)\n");
  puts("      --color MODE       auto, always, or never; honors NO_COLOR in auto\n");
  puts("  -h, --help             Show this help\n  -v, --version          Show release version\n");
  return 0;
}
fn listlogos(raw:bool)->i32 {
  if !raw {puts("Builtin logos:\n");}
  for i in 0..logos::count() {
    if raw {puts(logos::name(i));put(10);} else {
      unsigned(i+1);puts(") ");if i<9 {space(1);}
      let aliases=logos::aliases(i);put(34);
      for j in 0..core::len(aliases) {let b=core::byte_at(aliases,j);if b==124 {puts("\" \"");} else {put(b);}}
      puts("\" \n");
    }
  }
  if !raw {puts("\nCustom logos:\n");} return 0;
}
struct Line {next:u64, columns:u64}
fn unicodewidth(cp:u32)->u64 {
  if cp<128 {return 1;}
  unsafe {let w=wcwidth(cp as i32);if w>=0 {return w as u64;}}
  if cp>=768 && cp<=879 {return 0;}
  if (cp>=4352 && cp<=4447) || (cp>=11904 && cp<=42191) || (cp>=44032 && cp<=55203) || (cp>=65281 && cp<=65376) || (cp>=127744 && cp<=129791) {return 2;}
  return 1;
}
// Only SGR sequences from the trusted compiled-in catalog ever reach the terminal.
fn artline(art:str,start:u64,colored:bool)->Line {
  let len=core::len(art);let mut i=start;let mut width:u64=0;
  while i<len {
    let b=core::byte_at(art,i);if b==10 {i+=1;break;}
    if b==27 && i+1<len && core::byte_at(art,i+1)==91 {
      let begin=i; i+=2;
      while i<len {let c=core::byte_at(art,i);i+=1;
        if c>=64 && c<=126 {if c==109 && colored {for j in begin..i {put(core::byte_at(art,j));}}break;}
      }
    } else if b<32 || b==127 {i+=1;}
    else {
      let mut bytes:u64=1;let mut cp:u32=b as u32;
      if b>=240 && b<245 {bytes=4;cp=(b&7) as u32;}
      else if b>=224 && b<=239 {bytes=3;cp=(b&15) as u32;}
      else if b>=194 && b<=223 {bytes=2;cp=(b&31) as u32;}
      if i+bytes>len {bytes=1;}
      let mut k:u64=1;while k<bytes {let c=core::byte_at(art,i+k);if (c&192)!=128 {bytes=1;break;}cp=(cp<<6)|((c&63) as u32);k+=1;}
      for j in i..i+bytes {put(core::byte_at(art,j));}
      width+=unicodewidth(cp);i+=bytes;
    }
  }
  return Line {next:i,columns:width};
}
fn artall(art:str,color:bool)->i32 {
  let mut i:u64=0;while i<core::len(art) {let one=artline(art,i,color); i=one.next;put(10);}return 0;
}
fn textval(p:u64,n:u64)->i32 {
  for i in 0..n {let b=byte(p+i);if b>=32 && b!=127 {put(b);} else if b==9 {put(32);}}
  return 0;
}
fn nibble(n:u8)->u8 { if n<10 {return 48+n;} return 87+n; }
fn jsonval(p:u64,n:u64)->i32 {
  put(34);for i in 0..n {let b=byte(p+i);if b==34 || b==92 {put(92);put(b);}
    else if b<32 {puts("\\u00");put(nibble(b/16));put(nibble(b%16));} else {put(b);}}
  put(34);return 0;
}
fn value(id:i32,dst:u64)->u64 {
  let mut n:u64=0;
  unsafe {
    if id>=0 && id<=12 {n=system::value(id,dst,8192);}
    else if id>=13 && id<=18 {n=hardware::value((id-13) as u64,dst,8192);}
    else if id>=19 && id<=24 {n=desktop::value(id-19,dst,8192);}
    else if id>=28 && id<=33 {n=hardware::value((id-22) as u64,dst,8192);}
  }
  if n>8191 {return 0;}return n;
}
fn hex_palette(color:bool)->i32 {
  for k in 0..8 {
    if color {put(27);put(91);unsigned(30+k);put(109);}
    puts("●");if k!=7 {put(32);}
  }
  if color {csi("0m");}return 0;
}
fn logo_prefix(art:str,pos:u64,gap:u64,color:bool)->u64 {
  let a=artline(art,pos,color);
  if color {csi("0m");}
  if a.columns<gap {space(gap-a.columns);}else {space(1);}
  return a.next;
}
fn render(logo:i32,color:bool,js:bool,order:u64,norder:u64,data:u64,cfg:bool)->i32 {
  let mut art:str="";let mut w:u64=0;
  if logo>=0 && !js {art=logos::art(logo as u64);w=logos::width(logo as u64);}
  let mut pos:u64=0;let mut titlewidth:u64=0;let mut emitted:u64=0;
  if js {puts("[");}
  for k in 0..norder {
    let id=byte(order+k) as i32;let mut n:u64=0;let mut ptr=data;let mut key:u64=0;let mut literal:u64=0;
    if cfg {key=config::field(k,1);literal=config::field(k,2);}
    if literal!=0 {ptr=literal;n=config::length(ptr);}
    else if id<25 || id>=28 {n=value(id,data);if n==0 {continue;}}
    if js {
      if id<25 || id>=28 {
        if emitted!=0 {put(44);} puts("\n  {\"type\":\"");puts(label(id));put(34);if key!=0 {puts(",\"key\":");jsonval(key,config::length(key));}puts(",\"result\":");jsonval(ptr,n);put(125);emitted+=1;
      }
      continue;
    }
    if logo>=0 {pos=logo_prefix(art,pos,w+3,color);}
    if id==0 {
      titlewidth=n;if color {csi("1;36m");}textval(ptr,n);if color {csi("0m");}
    } else if id==25 {
      if titlewidth==0 {titlewidth=12;}if titlewidth>120 {titlewidth=120;}
      for j in 0..titlewidth {put(45);}
    } else if id==27 {hex_palette(color);}
    else if id!=26 {
      if color {csi("1;36m");}if key!=0 {textval(key,config::length(key));}else if id==17 {puts("Disk (/)");}else if id!=34 {puts(label(id));}if color {csi("0m");} if (key!=0 && config::length(key)>0) || (key==0 && id!=34) {puts(": ");}textval(ptr,n);
    }
    put(10);
  }
  if js {puts("\n]\n");}else{
    while pos<core::len(art) {let row=artline(art,pos,color);pos=row.next;put(10);}
  }
  return 0;
}
fn is_star(id:i32)->bool{
  if id<0{return false;}let nm=logos::name(id as u64);let target="Star of David";
  if core::len(nm)!=core::len(target){return false;}
  for i in 0..core::len(target){if core::byte_at(nm,i)!=core::byte_at(target,i){return false;}}return true;
}
fn finish_fetch(logo:i32,color:bool,json:bool,order:u64,count:u64,data:u64,cfg:bool,live:bool)->i32 {
  if !live {return render(logo,color,json,order,count,data,cfg);}
  let snap=reserve(10485760);
  if snap==0 {return render(logo,color,json,order,count,data,cfg);}
  unsafe {capture=snap;captured=0;}
  render(-1,color,false,order,count,data,cfg);
  let mut n:u64=0;
  unsafe {capture=0;n=captured;}
  let mut rc:i32=1;
  if n<10485760 {rc=star3d::live(color,snap,n,logos::art(logo as u64),logos::width(logo as u64) as i32,is_star(logo));}
  if rc==0 || rc==130 || rc==1 {
    // Leave a normal, static fetch in scrollback after normal or interrupt exit.
    // Reuse the cached values, not a second read of /proc or other collectors.
    if n<10485760 {
      let art=logos::art(logo as u64);let gap=logos::width(logo as u64)+3;
      let mut row:u64=0;let mut i:u64=0;
      while i<n {
        row=logo_prefix(art,row,gap,color);
        while i<n {let b=byte(snap+i);i+=1;put(b);if b==10 {break;}}
      }
      while row<core::len(art) {let tail=artline(art,row,color);row=tail.next;put(10);}
    }else {render(logo,color,false,order,count,data,cfg);}
  }
  unsafe{std::free_bytes(snap as *mut u8,10485760);}
  return rc;
}
fn run(argv:u64,n:u64,work:u64,data:u64)->i32 {
  let order=work+2048;
  let mut orderlen:u64=0;let mut config_path:u64=0;let mut logo_override=false;
  let mut selected:i32=-2;let mut colorMode:i32=0;let mut animate=true;let mut explicit_live=false;let mut phase:i32= -1;let mut pipe_mode=false;let mut action:i32=0;
  let mut json:bool=false;let mut structure:u64=0;let mut slen:u64=0;
  let mut pos=tokenlen(argv,n)+1;
  while pos<n {
    let arg=argv+pos;let total=tokenlen(arg,n-pos);pos+=total+1;
    let mut keylen:u64=0;while keylen<total && byte(arg+keylen)!=61 {keylen+=1;}
    let mut v:u64=0;let mut vn:u64=0;let mut inline:bool=false;
    if keylen<total {v=arg+keylen+1;vn=total-keylen-1;inline=true;}
    let next=argv+pos;let mut nextlen:u64=0;if pos<n {nextlen=tokenlen(next,n-pos);}
    let mut kind:i32=0;
    if same(arg,keylen,"--logo") || same(arg,keylen,"-l") {kind=1;}
    else if same(arg,keylen,"--color") {kind=2;}
    else if same(arg,keylen,"--structure") || same(arg,keylen,"-s") {kind=3;}
    else if same(arg,keylen,"--format") {kind=4;}
    else if same(arg,keylen,"--logo-type") {kind=5;}
    else if same(arg,keylen,"--frame-3d") {kind=7;}
    else if same(arg,keylen,"--config") || same(arg,keylen,"-c") {kind=6;}
    if kind!=0 {
      if !inline {if pos>=n || nextlen==0 || byte(next)==45 {return errarg("missing value for",arg,keylen);}v=next;vn=nextlen;pos+=nextlen+1;}
      if vn==0 {return errarg("empty value for",arg,keylen);}
      if kind==1 {
        logo_override=true; if same(v,vn,"none") {selected=-1;} else if same(v,vn,"auto") {selected=-2;}
        else {unsafe {selected=logos::find(v,vn);}if selected<0 {return errarg("unknown logo",v,vn);}}
      }else if kind==2 {
        if same(v,vn,"auto") {colorMode=0;}else if same(v,vn,"always") {colorMode=1;}else if same(v,vn,"never") {colorMode=2;}else {return errarg("expected auto, always or never",v,vn);}
      }else if kind==3 {structure=v;slen=vn;}
      else if kind==4 {if same(v,vn,"json") {json=true;}else if same(v,vn,"text") || same(v,vn,"default") {json=false;}else{return errarg("unknown output format",v,vn);}}
      else if kind==7{if vn>3{return err("expected frame angle 0-359");}phase=0;for j in 0..vn{let d=byte(v+j);if d<48 || d>57{return err("expected frame angle 0-359");}phase=phase*10+(d as i32)-48;}if phase>359{return err("expected frame angle 0-359");}}
      else if kind==6 {if same(v,vn,"none") {config_path=0;}else {config_path=v;}}
      else {if same(v,vn,"none") {selected=-1;logo_override=true;}else if !same(v,vn,"builtin") && !same(v,vn,"auto") {return errarg("unsupported logo type",v,vn);}}
    } else if same(arg,keylen,"--pipe") {
      if !inline && pos<n && (booltrue(next,nextlen)||boolfalse(next,nextlen)) {v=next;vn=nextlen;pos+=vn+1;}
      if v==0 || booltrue(v,vn) {colorMode=2;pipe_mode=true;}else if boolfalse(v,vn) {colorMode=1;pipe_mode=false;}else {return errarg("expected true or false for --pipe",v,vn);}
    } else if inline {return errarg("unexpected value or unknown option",arg,total);}
    else if same(arg,keylen,"-h") || same(arg,keylen,"--help") {return help();}
    else if same(arg,keylen,"-v") || same(arg,keylen,"--version") {puts("SilFetch 0.2.0 (Silbón, x86_64-linux)\n");return 0;}
    else if same(arg,keylen,"--star-3d") {animate=true;explicit_live=true;logo_override=true;let nr=copystr(work,"Star of David");unsafe {selected=logos::find(work,nr);}}
    else if same(arg,keylen,"--animate") {animate=true;explicit_live=true;}
    else if same(arg,keylen,"--static") || same(arg,keylen,"--no-animate"){animate=false;explicit_live=false;}
    else if same(arg,keylen,"--list-ai-logos") {action=6;}
    else if same(arg,keylen,"--list-logos") {action=1;}
    else if same(arg,keylen,"--list-logos-raw") {action=2;}
    else if same(arg,keylen,"--print-logos") {action=3;}
    else if same(arg,keylen,"--list-modules") {action=4;}
    else if same(arg,keylen,"--logo-only") {action=5;}
    else if same(arg,keylen,"--json") {json=true;}
    else if same(arg,keylen,"--no-color") {colorMode=2;}
    else {return errarg("unknown option",arg,total);}
  }
  let mut color:bool=false;let mut dumb=false;
  unsafe {copystr(work,"NO_COLOR");let nc=getenv(work as *const u8) as u64;
    copystr(work,"TERM");let term=getenv(work as *const u8) as u64;
    dumb=term!=0 && same(term,tokenlen(term,64),"dumb");
    color=colorMode==1 || (colorMode==0 && !dumb && isatty(1)!=0 && (nc==0 || byte(nc)==0));
    store(work,0);setlocale(0,work);
  }
  if action==6 {let first=logos::upstream_count();let end=first+logos::lab_count();for j in first..end {puts(logos::name(j));put(10);}return 0;}
  if action==1 || action==2 {return listlogos(action==2);}
  if action==3 {for j in 0..logos::count() {puts(logos::name(j));puts(":\n");artall(logos::art(j),color);}return 0;}
  if action==4 {for j in 0..35 {puts(label(j as i32));put(10);}return 0;}
  if config_path!=0 {
    let rc=config::load(config_path);
    if rc!=0 {
      if rc == -2 {return err("config must be a readable local regular file (max 256 KiB)");}
      if rc == -3 {return err("Command config modules are not supported; nothing was executed");}
      if rc == -4 {return err("unknown module in config; see --list-modules");}
      if rc == -5 {return err("config only supports literal format strings (Custom requires format)");}
      if rc == -6 {return err("config only supports builtin, auto or none logos");}
      return err("invalid or over-complex JSONC config");
    }
    let configured=config::logo_name();
    if !logo_override && configured!=0 {
      let len=config::length(configured);
      if same(configured,len,"none") {selected=-1;}
      else if !same(configured,len,"auto") {unsafe{selected=logos::find(configured,len);}if selected<0{return errarg("unknown built-in config logo",configured,len);}}
    }
  }
  if selected == -2 && !json {
    unsafe {let nr=system::value(13,work,1024);if nr>0 && nr<1024 {selected=logos::find(work,nr);}}
    if selected<0 {let nr=copystr(work,"Linux");unsafe {selected=logos::find(work,nr);}}
  }
  let mut live=false;
  if phase>=0 {
    if json || selected<0{return err("--frame-3d requires a built-in logo and text output");}
    return star3d::snapshot(color,logos::art(selected as u64),logos::width(selected as u64) as i32,is_star(selected),phase);
  }
  if animate && !json && selected>=0 {
    unsafe {live=!pipe_mode && !dumb && isatty(0)!=0 && isatty(1)!=0 && tcgetpgrp(0)==getpgrp() && tcgetpgrp(1)==getpgrp();
    }
    if !live && explicit_live {color=false;}
    if live && action==5{return star3d::live(color,0,0,logos::art(selected as u64),logos::width(selected as u64) as i32,is_star(selected));}
  }
  if action==5 {if selected>=0 {return artall(logos::art(selected as u64),color);}return 0;}
  if structure==0 && config_path!=0 && config::count()>=0 {
    let count=config::count() as u64;
    for i in 0..count {store(order+i,config::field(i,0) as u8);}
    return finish_fetch(selected,color,json,order,count,data,true,live);
  }
  if structure==0 {
    structure=work+1024;slen=copystr(structure,"Title:Separator:OS:Host:Kernel:Uptime:Packages:Shell:Display:DE:WM:WMTheme:Theme:Icons:Font:Cursor:Terminal:TerminalFont:CPU:GPU:Memory:Swap:Disk:Battery:PowerAdapter:Locale:Break:Colors");
  }
  let mut start:u64=0;
  while start<=slen {
    let mut end=start;while end<slen && byte(structure+end)!=58 { end+=1; }
    let id=findmod(structure+start,end-start);
    if id<0 {return errarg("unknown module",structure+start,end-start);}
    if orderlen>=1024 {return err("too many modules (maximum 1024)");}
    store(order+orderlen,id as u8); orderlen+=1;start=end+1;
  }
  return finish_fetch(selected,color,json,order,orderlen,data,false,live);
}
fn main()->i32 {
  // This program uses a zero-argument entry point. Linux exposes the original argument
  // byte sequence in /proc/self/cmdline. Refuse truncation, don't run a shell.
  let argmem=reserve(131073);let work=reserve(4096);let data=reserve(8192);let buf=reserve(65536);
  if argmem==0 || work==0 || data==0 || buf==0 {return 1;}
  unsafe {output=buf;}
  copystr(work,"/proc/self/cmdline"); let mut used:u64=0;
  unsafe {let fd=open(work,0);if fd<0 {return err("cannot read /proc/self/cmdline");}
    while used<131073 {let r=read(fd,argmem+used,131073-used);if r<0 {close(fd);return err("argument read failed");}if r==0 {break;}used+=r as u64;}
    close(fd);
  }
  if used>131072 {return err("argument list exceeds 128 KiB");}
  let ret=run(argmem,used,work,data);flush();
  unsafe {if failed {return 1;}}
  return ret;
}
