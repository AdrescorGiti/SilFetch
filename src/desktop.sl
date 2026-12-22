// Extra Linux desktop modules. Read user-selected preferences; never run a shell,
// import a profile, or guess a value for an absent setting. All OS I/O is local.
import core;
import std;

extern "C" fn getenv(name: *const u8) -> *mut u8;
extern "C" fn fopen(path: *const u8, mode: *const u8) -> *mut u8;
extern "C" fn fgets(out: *mut u8, size: i32, stream: *mut u8) -> *mut u8;
extern "C" fn fclose(stream: *mut u8) -> i32;

fn get(p:u64,i:u64)->u8 { unsafe { return *((p+i) as *const u8); } }
fn put(p:u64,i:u64,v:u8)->i32 { unsafe { *((p+i) as *mut u8)=v; } return 0; }
fn length(p:u64,cap:u64)->u64 {
    let mut i:u64=0;
    if p!=0 { while i<cap && get(p,i)!=0 { i+=1; } }
    return i;
}
fn copy(p:u64, n:u64, dest:u64, cap:u64)->u64 {
    if cap==0 { return 0; }
    let bytes=core::min_u64(n,cap-1);
    for i in 0..bytes { put(dest,i,get(p,i)); }
    put(dest,bytes,0); return bytes;
}
fn literal(s:str,dest:u64,cap:u64)->u64 {
    if cap==0 { return 0; }
    let n=core::min_u64(core::len(s),cap-1);
    for i in 0..n { put(dest,i,core::byte_at(s,i)); }
    put(dest,n,0); return n;
}
fn equals(p:u64,n:u64,s:str)->bool {
    if n!=core::len(s) { return false; }
    for i in 0..n { if get(p,i)!=core::byte_at(s,i) { return false; } }
    return true;
}
fn env(key:str,tmp:u64)->u64 {
    literal(key,tmp,256);
    unsafe { return getenv(tmp as *const u8) as u64; }
}
fn trim(c:u8)->bool { return c==32 || c==9 || c==10 || c==13; }
// w: a 16384-byte work area; 0..4096 path, 4096..8192 line,
// 8192..8448 for an env key or "r", 8704..10240 profile/temporary value.
fn path(w:u64,data:bool,file:str)->u64 {
    let mut base:u64=0;
    if data { base=env("XDG_DATA_HOME",w+8192); }
    else { base=env("XDG_CONFIG_HOME",w+8192); }
    let mut home=false;
    if base==0 || get(base,0)!=47 {
        base=env("HOME",w+8192); home=true;
    }
    if base==0 || get(base,0)!=47 { return 0; }
    let mut n=length(base,4000);
    if n>=4000 { return 0; }
    copy(base,n,w,4096);
    if home {
        if data { n+=literal("/.local/share",w+n,4096-n); }
        else { n+=literal("/.config",w+n,4096-n); }
    }
    if n+core::len(file)>=4096 { return 0; }
    return n+literal(file,w+n,4096-n);
}
// Returns a value from this precise INI section, not a matching key elsewhere.
// Skip oversized lines as a unit. The input is never executed or sourced.
fn entry(w:u64, group:str, key:str, out:u64, cap:u64)->u64 {
    literal("r",w+8192,4);
    let mut stream:u64=0;
    unsafe { stream=fopen(w as *const u8,(w+8192) as *const u8) as u64; }
    if stream==0 { return 0; }
    let line=w+4096;
    let mut foundGroup=false;
    let mut skip=false;
    let mut written:u64=0;
    let mut chunks:u64=0;
    while chunks<8192 {
        let mut ok:u64=0;
        unsafe { ok=fgets(line as *mut u8,4096,stream as *mut u8) as u64; }
        if ok==0 { break; }
        chunks+=1;
        let n=length(line,4095);
        let cont=n==4095 && get(line,n-1)!=10;
        if skip || cont { skip=cont; continue; }
        let mut a:u64=0;
        let mut b=n;
        while a<b && trim(get(line,a)) { a+=1; }
        while b>a && trim(get(line,b-1)) { b-=1; }
        if a>=b { continue; }
        let c=get(line,a);
        if c==35 || c==59 { continue; }
        if c==91 {
            foundGroup=b-a>=2 && get(line,b-1)==93 && equals(line+a+1,b-a-2,group);
            continue;
        }
        if !foundGroup { continue; }
        let mut e=a;
        while e<b && get(line,e)!=61 { e+=1; }
        if e==b { continue; }
        let mut k=e;
        while k>a && trim(get(line,k-1)) { k-=1; }
        if !equals(line+a,k-a,key) { continue; }
        e+=1; while e<b && trim(get(line,e)) { e+=1; }
        let mut clean=true;
        for j in e..b { let byte=get(line,j); if byte<32 || byte==127 { clean=false; } }
        if clean { written=copy(line+e,b-e,out,cap); }
        break;
    }
    unsafe { fclose(stream as *mut u8); }
    return written;
}
fn conf(w:u64,file:str,group:str,key:str,out:u64,cap:u64)->u64 {
    if path(w,false,file)==0 { return 0; }
    return entry(w,group,key,out,cap);
}
fn kde_setting(w:u64,file:str,fallback:str,group:str,key:str,out:u64,cap:u64)->u64 {
    let n=conf(w,file,group,key,out,cap);
    if n!=0 { return n; }
    return conf(w,fallback,group,key,out,cap);
}
fn gtk_setting(w:u64,key:str,out:u64,cap:u64)->u64 {
    let n=conf(w,"/gtk-3.0/settings.ini","Settings",key,out,cap);
    if n!=0 { return n; }
    return conf(w,"/gtk-4.0/settings.ini","Settings",key,out,cap);
}
fn eq_ascii_lower(p:u64,n:u64,s:str)->bool {
    if n!=core::len(s) { return false; }
    for i in 0..n {
        let mut ch=get(p,i);
        if ch>=65 && ch<=90 { ch+=32; }
        if ch!=core::byte_at(s,i) { return false; }
    }
    return true;
}
fn is_kde(w:u64)->bool {
    let p=env("XDG_CURRENT_DESKTOP",w+8192);
    if p==0 { return false; }
    let n=length(p,128); let mut a:u64=0; let mut i:u64=0;
    while i<=n {
        if i==n || get(p,i)==58 {
            if eq_ascii_lower(p+a,i-a,"kde") || eq_ascii_lower(p+a,i-a,"plasma") { return true; }
            a=i+1;
        }
        i+=1;
    }
    return false;
}
// Keep Qt's font family and point size only (KConfig stores additional fields).
fn qt_font(p:u64,n:u64,out:u64,cap:u64)->u64 {
    let mut i:u64=0;
    while i<n && get(p,i)!=44 { i+=1; }
    let mut used=copy(p,i,out,cap);
    if i==n || used==0 { return used; }
    i+=1;
    while i<n && trim(get(p,i)) { i+=1; }
    let first=i;
    while i<n && ((get(p,i)>=48 && get(p,i)<=57) || get(p,i)==46) { i+=1; }
    if i==first || i-first>8 || used+(i-first)+4>=cap { return used; }
    used+=literal(" (",out+used,cap-used);
    used+=copy(p+first,i-first,out+used,cap-used);
    used+=literal("pt)",out+used,cap-used);
    return used;
}
fn load_font(w:u64,out:u64,cap:u64,kde:bool)->u64 {
    let tmp=w+8704;
    if kde {
        let n=kde_setting(w,"/kdeglobals","/kdedefaults/kdeglobals","General","font",tmp,1536);
        if n>0 { return qt_font(tmp,n,out,cap); }
    }
    return gtk_setting(w,"gtk-font-name",out,cap);
}
fn terminal_font(w:u64,out:u64,cap:u64)->u64 {
    let mut isKonsole=env("KONSOLE_VERSION",w+8192)!=0;
    let term=env("TERM_PROGRAM",w+8192);
    if term!=0 && eq_ascii_lower(term,length(term,32),"konsole") { isKonsole=true; }
    if !isKonsole { return 0; }
    let tmp=w+8704;
    let n=conf(w,"/konsolerc","Desktop Entry","DefaultProfile",tmp,512);
    if n>0 && n<511 {
        let mut valid=true;
        for i in 0..n { if get(tmp,i)==47 || get(tmp,i)<32 { valid=false; } }
        if valid && !equals(tmp,n,".") && !equals(tmp,n,"..") {
            let base=path(w,true,"/konsole/");
            if base>0 && n<4096-base {
                copy(tmp,n,w+base,4096-base);
                let size=entry(w,"Appearance","Font",tmp,1536);
                if size>0 { return qt_font(tmp,size,out,cap); }
            }
        }
    }
    let m=kde_setting(w,"/kdeglobals","/kdedefaults/kdeglobals","General","fixed",tmp,1536);
    if m>0 { return qt_font(tmp,m,out,cap); }
    return 0;
}
// Read narrowly scoped known Linux AC supply names. On a desktop without an
// exposed AC supply or on an unrecognised adapter omit the field.
fn power(w:u64,out:u64,cap:u64)->u64 {
    for i in 0..5 {
        let mut supply="/sys/class/power_supply/AC/online";
        if i==1 { supply="/sys/class/power_supply/AC0/online"; }
        if i==2 { supply="/sys/class/power_supply/ACAD/online"; }
        if i==3 { supply="/sys/class/power_supply/ADP1/online"; }
        if i==4 { supply="/sys/class/power_supply/AC1/online"; }
        literal(supply,w,4096); literal("r",w+8192,4);
        let mut stream:u64=0; unsafe { stream=fopen(w as *const u8,(w+8192) as *const u8) as u64; }
        if stream!=0 {
            let mut result:u64=0;
            unsafe { result=fgets((w+4096) as *mut u8,16,stream as *mut u8) as u64; fclose(stream as *mut u8); }
            if result!=0 {
                let byte=get(w+4096,0);
                if byte==49 { return literal("Connected",out,cap); }
                if byte==48 { return literal("Disconnected",out,cap); }
            }
        }
    }
    return 0;
}
fn read_slot(slot:i32,w:u64,out:u64,cap:u64)->u64 {
    let tmp=w+8704;
    if slot==5 { return power(w,out,cap); }
    if slot==4 { return terminal_font(w,out,cap); }
    let kde=is_kde(w);
    if slot==0 {
        if !kde { return 0; }
        let n=kde_setting(w,"/kwinrc","/kdedefaults/kwinrc","org.kde.kdecoration2","Theme",tmp,1536);
        if n>16 && equals(tmp,16,"__aurorae__svg__") { return copy(tmp+16,n-16,out,cap); }
        return copy(tmp,n,out,cap);
    }
    if slot==1 {
        if kde {
            let n=kde_setting(w,"/kdeglobals","/kdedefaults/kdeglobals","Icons","Theme",out,cap);
            if n>0 { return n; }
        }
        return gtk_setting(w,"gtk-icon-theme-name",out,cap);
    }
    if slot==2 { return load_font(w,out,cap,kde); }
    if slot==3 {
        let p=env("XCURSOR_THEME",w+8192);
        if p!=0 {
            let n=length(p,256);
            let mut valid=n>0 && n<256;
            for i in 0..n { if get(p,i)<32 || get(p,i)==127 { valid=false; } }
            if valid { return copy(p,n,out,cap); }
        }
        if kde {
            let n=kde_setting(w,"/kcminputrc","/kdedefaults/kcminputrc","Mouse","cursorTheme",out,cap);
            if n>0 { return n; }
        }
        return gtk_setting(w,"gtk-cursor-theme-name",out,cap);
    }
    return 0;
}
// Caller supplies a writable cap-byte buffer; reserve one byte for NUL.
fn value(slot:i32,out:u64,cap:u64)->u64 {
    if out==0 || cap==0 { return 0; }
    put(out,0,0);
    if slot<0 || slot>5 { return 0; }
    let memory=std::alloc_bytes(16384);
    unsafe {
        let w=memory as u64; if w==0 { return 0; }
        let n=read_slot(slot,w,out,cap);
        std::free_bytes(memory,16384);
        return n;
    }
}
