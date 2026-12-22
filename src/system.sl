// Real Linux collectors for SilFetch. All parsing, formatting and selection use Silbón.
// Boundary contract: out is a writable region of cap bytes; size includes the trailing NUL.
// The Linux x86-64 dirent layout is specific to the supported target.
import core;
import std;

extern "C" fn fopen(path: *const u8, mode: *const u8) -> *mut u8;
extern "C" fn fclose(stream: *mut u8) -> i32;
extern "C" fn fgets(dest: *mut u8, capacity: i32, stream: *mut u8) -> *mut u8;
extern "C" fn getenv(name: *const u8) -> *mut u8;
extern "C" fn opendir(name: *const u8) -> *mut u8;
extern "C" fn readdir(dir: *mut u8) -> *mut u8;
extern "C" fn closedir(dir: *mut u8) -> i32;
extern "C" fn readlink(path: *const u8, dest: *mut u8, capacity: u64) -> i64;
extern "C" fn uname(dest: *mut u8) -> i32;
extern "C" fn getsid(pid: i32) -> i32;

fn byte(p: u64, i: u64) -> u8 { unsafe { return *((p+i) as *const u8); } }
fn put(p: u64, i: u64, v: u8) -> u64 { unsafe { *((p+i) as *mut u8)=v; } return i+1; }
fn length(p: u64, cap: u64) -> u64 {
    let mut i:u64=0;
    while i<cap { if byte(p,i)==0 { break; } i+=1; }
    return i;
}
fn literal(out:u64, cap:u64, s:str) -> u64 {
    if cap==0 { return 0; }
    let mut i:u64=0;
    while i+1<cap && i<core::len(s) { put(out,i,core::byte_at(s,i)); i+=1; }
    put(out,i,0);
    return i;
}
fn copy(out:u64,cap:u64,src:u64,limit:u64) -> u64 {
    if cap==0 { return 0; }
    let mut i:u64=0;
    while i+1<cap && i<limit {
        let c=byte(src,i);
        if c==0 || c==10 || c==13 { break; }
        put(out,i,c); i+=1;
    }
    put(out,i,0); return i;
}
fn eq(p:u64,n:u64,s:str) -> bool {
    if core::len(s)!=n { return false; }
    for i in 0..n { if byte(p,i)!=core::byte_at(s,i) { return false; } }
    return true;
}
fn prefix(p:u64,n:u64,s:str) -> bool {
    let m=core::len(s);
    if m>n { return false; }
    return eq(p,m,s);
}
fn decimal(out:u64, cap:u64, x:u64) -> u64 {
    if cap==0 { return 0; }
    let mut d:u64=1;
    while x/d>=10 { d*=10; }
    let mut i:u64=0;
    while d>0 && i+1<cap {
        put(out,i,48+(x/d%10) as u8); i+=1; d/=10;
    }
    put(out,i,0); return i;
}
fn number(p:u64,n:u64) -> u64 {
    let mut v:u64=0;
    for i in 0..n {
        let c=byte(p,i);
        if c<48 || c>57 { break; }
        if v>1844674407370955160 { break; }
        v=v*10+(c-48) as u64;
    }
    return v;
}
// Scratch memory layout within a private per-call 32 KiB arena:
// 0..4095 path; 4096..8191 key/small text; 8192..16383 line;
// 16384..24575 extra strings; 24576..28671 spare; 32760 mode.
fn openfile(t:u64,p:u64) -> u64 {
    literal(t+32760,8,"r");
    unsafe { return fopen(p as *const u8,(t+32760) as *const u8) as u64; }
}
fn openpath(t:u64,s:str) -> u64 { literal(t,4096,s); return openfile(t,t); }
fn shut(f:u64) -> i32 { unsafe { return fclose(f as *mut u8); } }
fn line(f:u64,out:u64,cap:u64) -> u64 {
    if cap<2 { if cap>0 { put(out,0,0); } return 0; }
    unsafe {
        if fgets(out as *mut u8,cap as i32,f as *mut u8) as u64==0 { put(out,0,0); return 0; }
    }
    return length(out,cap-1);
}
fn first(t:u64,f:u64,out:u64,cap:u64) -> u64 {
    if f==0 { return 0; }
    let n=line(f,t+8192,8192); shut(f);
    return copy(out,cap,t+8192,n);
}
fn textfile(t:u64,s:str,out:u64,cap:u64) -> u64 { return first(t,openpath(t,s),out,cap); }
fn field(t:u64,f:u64,k:str,out:u64,cap:u64) -> u64 {
    if f==0 { return 0; }
    let p=t+8192;
    let mut n=line(f,p,8192);
    while n>0 {
        let kn=core::len(k);
        if n>kn && prefix(p,n,k) && byte(p,kn)==61 {
            let mut a=kn+1;
            while n>a && (byte(p,n-1)==10 || byte(p,n-1)==13) { n-=1; }
            if n>a+1 {
                let q=byte(p,a);
                if (q==34 || q==39) && byte(p,n-1)==q { a+=1; n-=1; }
            }
            let mut j:u64=0;
            while a<n && j+1<cap {
                let mut ch=byte(p,a);
                // os-release quotes may escape backslash, quotes, dollar and backtick.
                if ch==92 && a+1<n {
                    let next=byte(p,a+1);
                    if next==92 || next==34 || next==39 || next==36 || next==96 { a+=1; ch=next; }
                }
                put(out,j,ch); j+=1; a+=1;
            }
            put(out,j,0); shut(f); return j;
        }
        n=line(f,p,8192);
    }
    shut(f); return 0;
}
fn os(t:u64,k:str,out:u64,cap:u64) -> u64 {
    let mut f=openpath(t,"/etc/os-release");
    if f==0 { f=openpath(t,"/usr/lib/os-release"); }
    return field(t,f,k,out,cap);
}
fn env(t:u64,name:str,out:u64,cap:u64) -> u64 {
    literal(t+4096,4096,name);
    unsafe {
        let p=getenv((t+4096) as *const u8) as u64;
        if p==0 { return 0; }
        return copy(out,cap,p,cap-1);
    }
}
fn directories(t:u64,path:str) -> u64 {
    literal(t,4096,path); unsafe { return opendir(t as *const u8) as u64; }
}
fn next(dir:u64) -> u64 { unsafe { return readdir(dir as *mut u8) as u64; } }
fn done(dir:u64) -> i32 { unsafe { return closedir(dir as *mut u8); } }
// dirent.d_reclen (16), d_type (18) and d_name (19); bound all reads to this record.
fn name_len(entry:u64) -> u64 {
    let sz=byte(entry,16) as u64 + (byte(entry,17) as u64)*256;
    if sz<=19 { return 0; }
    return length(entry+19,sz-19);
}
// Count installed Flatpak applications without counting runtimes / SDKs as apps.
fn named_subdirs(d:u64) -> u64 {
    if d==0 { return 0; }
    let mut cnt:u64=0; let mut e=next(d);
    while e!=0 {
        let n=name_len(e);
        if n>0 && byte(e+19,0)!=46 && byte(e,18)==4 {cnt+=1;}
        e=next(d);
    }
    done(d); return cnt;
}
fn flatpaks(t:u64) -> u64 {
    let global=named_subdirs(directories(t,"/var/lib/flatpak/app"));
    let mut n=env(t,"XDG_DATA_HOME",t,4096); if n==0 {
        n=env(t,"HOME",t,4096); if n==0 || n>3950 {return global;}
        n+=literal(t+n,4096-n,"/.local/share");
    }
    if n>4000 {return global;}
    literal(t+n,4096-n,"/flatpak/app");
    let mut d:u64=0; unsafe {d=opendir(t as *const u8) as u64;}
    return global+named_subdirs(d);
}
fn pkgformat(t:u64,out:u64,cap:u64,count:u64,manager:str) -> u64 {
    let mut j:u64=0;
    if count>0 {j=decimal(out,cap,count); j+=literal(out+j,cap-j,manager);}
    let fp=flatpaks(t); if fp>0 {
        if j>0 {j+=literal(out+j,cap-j,", ");}
        j+=decimal(out+j,cap-j,fp); j+=literal(out+j,cap-j," (flatpak apps)");
    }
    return j;
}
fn packages(t:u64,out:u64,cap:u64) -> u64 {
    let d=directories(t,"/var/lib/pacman/local");
    let mut count:u64=0;
    if d!=0 {
        let mut e=next(d);
        while e!=0 {
            let n=name_len(e);
            if n>0 && byte(e+19,0)!=46 {
                if byte(e,18)==4 { count+=1; }
                else if byte(e,18)==0 {
                    // DT_UNKNOWN: check the directory's package record rather than counting random files.
                    let mut j=literal(t,4096,"/var/lib/pacman/local/");
                    j+=copy(t+j,4096-j,e+19,n); literal(t+j,4096-j,"/desc");
                    let fd=openfile(t,t); if fd!=0 {count+=1; shut(fd);}
                }
            }
            e=next(d);
        }
        done(d);
        if count>0 { return pkgformat(t,out,cap,count," (pacman)"); }
    }
    let fd=openpath(t,"/var/lib/dpkg/status");
    if fd!=0 {
        let p=t+8192;
        let mut n=line(fd,p,8192);
        while n>0 {
            while n>0 && (byte(p,n-1)==10 || byte(p,n-1)==13) { n-=1; }
            if eq(p,n,"Status: install ok installed") || eq(p,n,"Status: hold ok installed") {count+=1;}
            n=line(fd,p,8192);
        }
        shut(fd);
        if count>0 { return pkgformat(t,out,cap,count," (dpkg)"); }
    }
    // Alpine installed DB uses a P:name field per installed package.
    let apk=openpath(t,"/lib/apk/db/installed");
    if apk!=0 {
        let p=t+8192;
        let mut n=line(apk,p,8192);
        while n>0 { if prefix(p,n,"P:") { count+=1; } n=line(apk,p,8192); }
        shut(apk);
        if count>0 { return pkgformat(t,out,cap,count," (apk)"); }
    }
    return pkgformat(t,out,cap,0,"");
}
fn uptime(t:u64,out:u64,cap:u64) -> u64 {
    let n=textfile(t,"/proc/uptime",t+16384,2048);
    if n==0 { return 0; }
    let v=number(t+16384,n);
    let days=v/86400;
    let hours=(v/3600)%24;
    let minutes=(v/60)%60;
    let mut j:u64=0;
    if days>0 {
        j+=decimal(out+j,cap-j,days); j+=literal(out+j,cap-j,"d ");
    }
    if hours>0 || days>0 {
        j+=decimal(out+j,cap-j,hours); j+=literal(out+j,cap-j,"h ");
    }
    j+=decimal(out+j,cap-j,minutes); return j+literal(out+j,cap-j,"m");
}
fn display(t:u64,out:u64,cap:u64) -> u64 {
    let d=directories(t,"/sys/class/drm"); if d==0 { return 0; }
    let mut used:u64=0;
    let mut e=next(d);
    while e!=0 {
        let n=name_len(e); let name=e+19;
        if prefix(name,n,"card") {
            let mut hy:u64=0;
            for i in 0..n { if byte(name,i)==45 { hy=i; break; } }
            if hy>0 && hy+1<n {
                let mut j=literal(t,4096,"/sys/class/drm/");
                j+=copy(t+j,4096-j,name,n);
                literal(t+j,4096-j,"/status");
                let conn=first(t,openfile(t,t),t+16384,2048);
                if eq(t+16384,conn,"connected") {
                    literal(t+j,4096-j,"/modes");
                    let mode=first(t,openfile(t,t),t+16384,2048);
                    if used>0 { used+=literal(out+used,cap-used,", "); }
                    used+=copy(out+used,cap-used,name+hy+1,n-hy-1);
                    if mode>0 {
                        used+=literal(out+used,cap-used," (");
                        used+=copy(out+used,cap-used,t+16384,mode);
                        used+=literal(out+used,cap-used," preferred)");
                    }
                }
            }
        }
        e=next(d);
    }
    done(d); return used;
}
fn window_manager(t:u64,out:u64,cap:u64) -> u64 {
    // Plasma may launch KWin in a different POSIX session via systemd --user.
    // A KDE session plus an active KWin unit is stronger evidence than inferring WM from DE.
    let de=env(t,"XDG_CURRENT_DESKTOP",t+16384,2048);
    if eq(t+16384,de,"KDE") {
        let runtime=env(t,"XDG_RUNTIME_DIR",t,4096);
        if runtime>0 && runtime<3960 && byte(t,0)==47 {
            literal(t+runtime,4096-runtime,"/systemd/units/invocation:plasma-kwin_wayland.service");
            unsafe {if readlink(t as *const u8,(t+24576) as *mut u8,64)>0 {return literal(out,cap,"KWin (Wayland)");}}
            literal(t+runtime,4096-runtime,"/systemd/units/invocation:plasma-kwin_x11.service");
            unsafe {if readlink(t as *const u8,(t+24576) as *mut u8,64)>0 {return literal(out,cap,"KWin (X11)");}}
        }
    }
    // Otherwise only claim a compositor actually found in our login session.
    let mut sid:i32=0; unsafe { sid=getsid(0); }
    if sid<0 { return 0; }
    let d=directories(t,"/proc"); if d==0 { return 0; }
    let mut e=next(d);
    while e!=0 {
        let n=name_len(e); let p=e+19;
        if n>0 && n<10 && byte(p,0)>=48 && byte(p,0)<=57 {
            let procid=number(p,n) as i32;
            let mut matchsession=false; unsafe { matchsession=getsid(procid)==sid; }
            if matchsession {
                let mut j=literal(t,4096,"/proc/"); j+=copy(t+j,4096-j,p,n);
                literal(t+j,4096-j,"/comm");
                let text=t+16384; let sz=first(t,openfile(t,t),text,2048);
                if eq(text,sz,"kwin_wayland") || eq(text,sz,"kwin_x11") {done(d); return literal(out,cap,"KWin");}
                if eq(text,sz,"gnome-shell") {done(d); return literal(out,cap,"Mutter");}
                if eq(text,sz,"sway") || eq(text,sz,"Hyprland") || eq(text,sz,"xfwm4") || eq(text,sz,"i3") || eq(text,sz,"labwc") || eq(text,sz,"wayfire") || eq(text,sz,"openbox") || eq(text,sz,"niri") || eq(text,sz,"cinnamon") || eq(text,sz,"marco") {done(d); return copy(out,cap,text,sz);}
            }
        }
        e=next(d);
    }
    done(d);
    if env(t,"SWAYSOCK",t+16384,2048)>0 {return literal(out,cap,"sway");}
    if env(t,"HYPRLAND_INSTANCE_SIGNATURE",t+16384,2048)>0 {return literal(out,cap,"Hyprland");}
    return 0;
}
fn theme(t:u64,out:u64,cap:u64) -> u64 {
    let gtk=env(t,"GTK_THEME",out,cap); if gtk>0 { return gtk; }
    let mut n=env(t,"XDG_CONFIG_HOME",t,4096);
    if n==0 {
        n=env(t,"HOME",t,4096); if n==0 || n>4000 { return 0; }
        n+=literal(t+n,4096-n,"/.config");
    }
    if n>4000 { return 0; }
    // Do not inspect an unrelated GTK/KDE configuration from a different live desktop.
    let de=env(t,"XDG_CURRENT_DESKTOP",t+16384,2048);
    if prefix(t+16384,de,"KDE") {
        literal(t+n,4096-n,"/kdeglobals");
        return field(t,openfile(t,t),"ColorScheme",out,cap);
    }
    literal(t+n,4096-n,"/gtk-3.0/settings.ini");
    return field(t,openfile(t,t),"gtk-theme-name",out,cap);
}
fn basename(s:u64,n:u64,out:u64,cap:u64) -> u64 {
    let mut start:u64=0; for i in 0..n { if byte(s,i)==47 {start=i+1;} }
    return copy(out,cap,s+start,n-start);
}
fn identity(t:u64,out:u64,cap:u64) -> u64 {
    let mut j=env(t,"USER",out,cap);
    if j==0 { j=env(t,"LOGNAME",out,cap); }
    let host=textfile(t,"/proc/sys/kernel/hostname",t+16384,2048);
    if j>0 && host>0 { j+=literal(out+j,cap-j,"@"); }
    if host>0 { j+=copy(out+j,cap-j,t+16384,host); }
    return j;
}
fn val(t:u64,slot:i32,out:u64,cap:u64) -> u64 {
    if slot==0 { return identity(t,out,cap); }
    if slot==1 {
        let mut n=os(t,"PRETTY_NAME",out,cap);
        if n==0 { n=os(t,"NAME",out,cap); }
        if n==0 { n=literal(out,cap,"Linux"); }
        // Linux struct utsname has six 65-byte fields; machine is field 4.
        unsafe {if uname((t+16384) as *mut u8)==0 {
            let machine=t+16384+260; let m=length(machine,65);
            if m>0 {n+=literal(out+n,cap-n," "); n+=copy(out+n,cap-n,machine,m);}
        }}
        return n;
    }
    if slot==2 {
        let n=textfile(t,"/sys/class/dmi/id/product_name",out,cap);
        if n>0 && !eq(out,n,"System Product Name") && !eq(out,n,"To Be Filled By O.E.M.") { return n; }
        return textfile(t,"/sys/class/dmi/id/board_name",out,cap);
    }
    if slot==3 {
        let n=textfile(t,"/proc/sys/kernel/osrelease",t+16384,2048); if n==0 {return 0;}
        let j=literal(out,cap,"Linux "); return j+copy(out+j,cap-j,t+16384,n);
    }
    if slot==4 { return uptime(t,out,cap); }
    if slot==5 { return packages(t,out,cap); }
    if slot==6 {
        let n=env(t,"SHELL",t+16384,2048);
        return basename(t+16384,n,out,cap);
    }
    if slot==7 {
        let tp=env(t,"TERM_PROGRAM",out,cap); if tp>0 {return tp;}
        if env(t,"KONSOLE_VERSION",t+16384,2048)>0 { return literal(out,cap,"Konsole"); }
        if env(t,"KITTY_WINDOW_ID",t+16384,2048)>0 {return literal(out,cap,"kitty");}
        if env(t,"ALACRITTY_WINDOW_ID",t+16384,2048)>0 {return literal(out,cap,"Alacritty");}
        if env(t,"GNOME_TERMINAL_SCREEN",t+16384,2048)>0 {return literal(out,cap,"GNOME Terminal");}
        let term=env(t,"TERM",out,cap); if term>0 { return term+literal(out+term,cap-term," (TERM)"); }
        return 0;
    }
    if slot==8 { return display(t,out,cap); }
    if slot==9 {
        let mut n=env(t,"XDG_CURRENT_DESKTOP",out,cap);
        if n==0 { n=env(t,"DESKTOP_SESSION",out,cap); }
        let typ=env(t,"XDG_SESSION_TYPE",t+16384,2048);
        if typ>0 {
            if n>0 { n+=literal(out+n,cap-n," ("); n+=copy(out+n,cap-n,t+16384,typ); return n+literal(out+n,cap-n,")"); }
            return copy(out,cap,t+16384,typ);
        }
        return n;
    }
    if slot==10 { return window_manager(t,out,cap); }
    if slot==11 { return theme(t,out,cap); }
    if slot==12 {
        let n=env(t,"LC_ALL",out,cap); if n>0 {return n;}
        let c=env(t,"LC_CTYPE",out,cap); if c>0 {return c;}
        return env(t,"LANG",out,cap);
    }
    if slot==13 { return os(t,"ID",out,cap); }
    return 0;
}
// Normalize untrusted host text in place: preserve valid UTF-8, but remove terminal C0/C1,
// bidi overrides, and invalid or incomplete code units (including truncation at a buffer edge).
fn sanitize(p:u64,n:u64) -> u64 {
    let mut r:u64=0; let mut w:u64=0;
    while r<n {
        let a=byte(p,r);
        if a<128 {
            if a>=32 && a!=127 { put(p,w,a); w+=1; }
            r+=1; continue;
        }
        let mut size:u64=0;
        if a>=194 && a<=223 {size=2;}
        else if a>=224 && a<=239 {size=3;}
        else if a>=240 && a<=244 {size=4;}
        if size==0 || size>n-r { r+=1; continue; }
        let b=byte(p,r+1);
        let mut ok=b>=128 && b<=191;
        if a==224 && b<160 || a==237 && b>=160 || a==240 && b<144 || a==244 && b>=144 {ok=false;}
        for k in 2..size {let x=byte(p,r+k); if x<128 || x>191 {ok=false;}}
        if !ok {r+=1; continue;}
        let mut safe=true;
        if a==194 && b<160 {safe=false;}
        if a==226 && size==3 {
            let c=byte(p,r+2);
            if b==128 && c>=170 && c<=174 || b==129 && c>=166 && c<=169 {safe=false;}
        }
        if safe {for k in 0..size {put(p,w+k,byte(p,r+k));} w+=size;}
        r+=size;
    }
    put(p,w,0); return w;
}
fn value(slot:i32,out:u64,cap:u64) -> u64 {
    if out==0 || cap==0 { return 0; }
    put(out,0,0); if cap==1 { return 0; }
    let t=std::alloc_bytes(32768);
    unsafe {
        let addr=t as u64;
        if addr==0 {return 0;}
        let n=val(addr,slot,out,cap);
        std::free_bytes(t,32768);
        return sanitize(out,n);
    }
}
