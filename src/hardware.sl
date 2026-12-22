// Linux x86-64 collectors. The only external code is libc's thin OS interface.
// No shell, child process, Fastfetch, network access or privilege required.
// value(slot, dst, cap) writes at most cap-1 bytes, then NUL. It returns the
// usable UTF-8/ASCII byte length; an unavailable optional device gives 0.
import core;
import std;
extern "C" fn openat64(dir: i32, path: u64, flags: i32, mode: u32) -> i32;
extern "C" fn pread64(fd: i32, dst: u64, size: u64, offset: i64) -> i64;
extern "C" fn close(fd: i32) -> i32;
extern "C" fn get_nprocs() -> i32;
extern "C" fn statfs64(path: u64, buffer: u64) -> i32;
extern "C" fn opendir(name: *const u8) -> *mut u8;
extern "C" fn readdir(dir: *mut u8) -> *mut u8;
extern "C" fn closedir(dir: *mut u8) -> i32;

fn rb(p: u64) -> u8 {
    unsafe { return *(p as *const u8); }
}
fn wb(p: u64, b: u8) -> u64 {
    unsafe { *(p as *mut u8) = b; }
    return 0;
}
fn word(p: u64) -> u64 {
    unsafe { return *(p as *const u64); }
}
// 'end' is the current byte count. All append helpers leave a valid C string.
fn byte(dst: u64, cap: u64, end: u64, c: u8) -> u64 {
    if cap == 0 || end >= cap - 1 { return end; }
    wb(dst + end, c);
    wb(dst + end + 1, 0);
    return end + 1;
}
fn lit(dst: u64, cap: u64, end: u64, s: str) -> u64 {
    let mut n = end;
    for i in 0..core::len(s) {
        n = byte(dst, cap, n, core::byte_at(s, i));
    }
    return n;
}
fn cat(dst: u64, cap: u64, end: u64, src: u64, length: u64) -> u64 {
    let mut n = end;
    let mut i: u64 = 0;
    while i < length {
        let c = rb(src + i);
        if c == 0 { break; }
        if c < 128 {
            if c >= 32 && c != 127 { n = byte(dst, cap, n, c); }
            i += 1;
            continue;
        }
        // Keep kernel-provided UTF-8 intact even in a short output buffer.
        // Malformed sequences and C1 terminal controls are not forwarded.
        let mut width: u64 = 0;
        if c >= 194 && c <= 223 { width=2; }
        else if c >= 224 && c <= 239 { width=3; }
        else if c >= 240 && c <= 244 { width=4; }
        if width == 0 || width > length - i {
            n=byte(dst,cap,n,63); i+=1; continue;
        }
        let mut good=true;
        for j in 1..width {
            let b=rb(src+i+j);
            if b<128 || b>191 { good=false; break; }
        }
        let second=rb(src+i+1);
        if (c==224 && second<160) || (c==237 && second>=160)
            || (c==240 && second<144) || (c==244 && second>=144) { good=false; }
        if !good { n=byte(dst,cap,n,63); i+=1; continue; }
        if c==194 && second<160 { i+=width; continue; }
        if cap<=n || width>=cap-n { break; }
        for j in 0..width { n=byte(dst,cap,n,rb(src+i+j)); }
        i+=width;
    }
    return n;
}
fn num(dst: u64, cap: u64, end: u64, x: u64) -> u64 {
    let mut p: u64 = 1;
    while p <= x / 10 { p *= 10; }
    let mut n = end;
    while p > 0 {
        n = byte(dst, cap, n, ((x / p) % 10 + 48) as u8);
        p = p / 10;
    }
    return n;
}
// Parse an unsigned leading decimal. Missing/malformed values return all ones.
const ABSENT: u64 = 18446744073709551615;
fn uint(p: u64, n: u64) -> u64 {
    let mut i: u64 = 0;
    while i < n && (rb(p + i) == 32 || rb(p + i) == 9) { i += 1; }
    let first = i;
    let mut v: u64 = 0;
    while i < n {
        let c = rb(p + i);
        if c < 48 || c > 57 { break; }
        if v > (ABSENT - (c as u64 - 48)) / 10 { return ABSENT; }
        v = v * 10 + (c as u64 - 48);
        i += 1;
    }
    if i == first { return ABSENT; }
    return v;
}
fn readpath(path: u64, dst: u64, cap: u64) -> u64 {
    if cap < 2 { return 0; }
    wb(dst, 0);
    unsafe {
        let fd = openat64(-100, path, 524288, 0);
        if fd < 0 { return 0; }
        let cnt = pread64(fd, dst, cap - 1, 0);
        close(fd);
        if cnt < 1 { return 0; }
        wb(dst + cnt as u64, 0);
        return cnt as u64;
    }
}
fn readlit(s: str, path: u64, out: u64, cap: u64) -> u64 {
    lit(path, 256, 0, s);
    return readpath(path, out, cap);
}
// Return start/length of an exact line field, accepting whitespace before the
// delimiter (proc cpuinfo) and whitespace after (meminfo). Never crosses a line.
struct Span { start: u64, len: u64 }
fn field(data: u64, total: u64, key: str, delimiter: u8) -> Span {
    let len = core::len(key);
    let mut i: u64 = 0;
    while i < total {
        let start = i;
        while i < total && rb(data + i) != 10 { i += 1; }
        let limit = i;
        if i < total { i += 1; }
        if limit - start <= len { continue; }
        let mut j: u64 = 0;
        while j < len && rb(data + start + j) == core::byte_at(key, j) { j += 1; }
        if j != len { continue; }
        let mut at = start + j;
        while at < limit && (rb(data + at) == 32 || rb(data + at) == 9) { at += 1; }
        if at >= limit || rb(data + at) != delimiter { continue; }
        at += 1;
        while at < limit && (rb(data + at) == 32 || rb(data + at) == 9) { at += 1; }
        let mut last = limit;
        while last > at && rb(data + last - 1) <= 32 { last -= 1; }
        return Span { start: data + at, len: last - at };
    }
    return Span { start: 0, len: 0 };
}
fn memval(data: u64, n: u64, key: str) -> u64 {
    let v = field(data, n, key, 58);
    return uint(v.start, v.len);
}
fn fixed(dst: u64, cap: u64, end: u64, hundredths: u64) -> u64 {
    let mut n = num(dst, cap, end, hundredths / 100);
    n = byte(dst, cap, n, 46);
    n = byte(dst, cap, n, (hundredths / 10 % 10 + 48) as u8);
    return byte(dst, cap, n, (hundredths % 10 + 48) as u8);
}
fn size(dst: u64, cap: u64, end: u64, kib: u64) -> u64 {
    if kib < 1024 { return lit(dst, cap, num(dst, cap, end, kib), " KiB"); }
    let mut div: u64 = 1024;
    let mut units: u64 = 1;
    while kib / div >= 1024 && units < 4 { div *= 1024; units += 1; }
    let value = (kib / div) * 100 + ((kib % div) * 100 + div / 2) / div;
    let n = fixed(dst, cap, end, value);
    if units == 1 { return lit(dst, cap, n, " MiB"); }
    if units == 2 { return lit(dst, cap, n, " GiB"); }
    if units == 3 { return lit(dst, cap, n, " TiB"); }
    return lit(dst, cap, n, " PiB");
}
fn usepair(dst: u64, cap: u64, total: u64, free: u64) -> u64 {
    if total == 0 || free > total { return 0; }
    let used = total - free;
    let mut n = size(dst, cap, 0, used);
    n = lit(dst, cap, n, " / ");
    n = size(dst, cap, n, total);
    n = lit(dst, cap, n, " (");
    n = num(dst, cap, n, (used * 100 + total / 2) / total);
    return lit(dst, cap, n, "%)");
}
fn mem(dst: u64, cap: u64, w: u64, swap: bool) -> u64 {
    let p = w + 1024;
    let n = readlit("/proc/meminfo", w, p, 8192);
    if n == 0 { return 0; }
    let mut total = memval(p, n, "MemTotal");
    let mut avail = memval(p, n, "MemAvailable");
    if swap {
        total = memval(p, n, "SwapTotal");
        avail = memval(p, n, "SwapFree");
        if total == 0 { return lit(dst, cap, 0, "Disabled"); }
    } else {
        if avail == ABSENT {
            // Very old Linux: an estimate of reclaimable memory.
            let mf = memval(p, n, "MemFree");
            let b = memval(p, n, "Buffers");
            let c = memval(p, n, "Cached");
            if mf != ABSENT && b != ABSENT && c != ABSENT { avail = mf + b + c; }
        }
    }
    if total == ABSENT || avail == ABSENT { return 0; }
    return usepair(dst, cap, total, avail);
}
fn cpu(dst: u64, cap: u64, w: u64) -> u64 {
    let p = w + 1024;
    let n = readlit("/proc/cpuinfo", w, p, 8192);
    let name = field(p, n, "model name", 58);
    if name.len == 0 { return 0; }
    let mut end = cat(dst, cap, 0, name.start, name.len);
    unsafe {
        let threads = get_nprocs();
        if threads > 0 {
            end = lit(dst, cap, end, " (");
            end = num(dst, cap, end, threads as u64);
            end = lit(dst, cap, end, ")");
        }
    }
    let f = readlit("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq", w, p, 64);
    let khz = uint(p, f);
    if khz != ABSENT && khz > 0 {
        end = lit(dst, cap, end, " @ ");
        end = fixed(dst, cap, end, (khz + 5000) / 10000);
        end = lit(dst, cap, end, " GHz");
    }
    return end;
}
fn disk(dst: u64, cap: u64, w: u64) -> u64 {
    lit(w, 256, 0, "/");
    let p = w + 1024;
    // Linux x86-64 statfs64: type, block size, blocks, free blocks, ...
    unsafe { if statfs64(w, p) != 0 { return 0; } }
    let ftype = word(p);
    let bs = word(p + 8);
    if bs == 0 { return 0; }
    let total = word(p + 16);
    let free = word(p + 24);
    if total > ABSENT / bs || free > total { return 0; }
    let n = usepair(dst, cap, total * bs / 1024, free * bs / 1024);
    if n == 0 { return 0; }
    if ftype == 0x9123683e { return lit(dst, cap, n, " - btrfs"); }
    if ftype == 0xef53 { return lit(dst, cap, n, " - ext"); }
    if ftype == 0x58465342 { return lit(dst, cap, n, " - xfs"); }
    if ftype == 0x794c7630 { return lit(dst, cap, n, " - overlay"); }
    if ftype == 0x2fc12fc1 { return lit(dst, cap, n, " - zfs"); }
    if ftype == 0x01021994 { return lit(dst, cap, n, " - tmpfs"); }
    if ftype == 0xf2f52010 { return lit(dst, cap, n, " - f2fs"); }
    return n;
}
fn gpu(dst: u64, cap: u64, w: u64) -> u64 {
    let info = w + 1024;
    let secondary = w + 6144;
    let mut end: u64 = 0;
    for id in 0..32 {
        let mut path = lit(w, 256, 0, "/sys/class/drm/card");
        path = num(w, 256, path, id);
        lit(w, 256, path, "/device/uevent");
        let n = readpath(w, info, 4096);
        if n == 0 { continue; }
        let slot = field(info, n, "PCI_SLOT_NAME", 61);
        let driver = field(info, n, "DRIVER", 61);
        let pci = field(info, n, "PCI_ID", 61);
        let class = field(info, n, "PCI_CLASS", 61);
        // Ignore auxiliary sound, compute and other non-display PCI functions.
        if class.len > 0 && rb(class.start) != 51 { continue; }
        let mut model = Span { start: 0, len: 0 };
        if slot.len > 0 {
            path = lit(w, 256, 0, "/proc/driver/nvidia/gpus/");
            path = cat(w, 256, path, slot.start, slot.len);
            lit(w, 256, path, "/information");
            let nn = readpath(w, secondary, 4096);
            model = field(secondary, nn, "Model", 58);
            if model.len == 0 {
                path = lit(w, 256, 0, "/run/udev/data/+pci:");
                cat(w, 256, path, slot.start, slot.len);
                let u = readpath(w, secondary, 4096);
                model = field(secondary, u, "E:ID_MODEL_FROM_DATABASE", 61);
            }
        }
        if model.len == 0 && driver.len == 0 && pci.len == 0 { continue; }
        if end > 0 { end = lit(dst, cap, end, "; "); }
        if model.len > 0 { end = cat(dst, cap, end, model.start, model.len); }
        else {
            if driver.len > 0 { end = cat(dst, cap, end, driver.start, driver.len); }
            if pci.len > 0 {
                if driver.len > 0 { end = byte(dst, cap, end, 32); }
                end = cat(dst, cap, end, pci.start, pci.len);
            }
        }
    }
    return end;
}
fn same(p: u64, n: u64, s: str) -> bool {
    if n != core::len(s) { return false; }
    for i in 0..n { if rb(p + i) != core::byte_at(s, i) { return false; } }
    return true;
}
// Return the first line without trailing CR/LF/whitespace.
fn trim(p: u64, length: u64) -> u64 {
    let mut n: u64 = 0;
    while n < length && rb(p + n) >= 32 { n += 1; }
    while n > 0 && rb(p + n - 1) == 32 { n -= 1; }
    return n;
}
fn file_append(path: str, w: u64, dst: u64, cap: u64, end: u64) -> u64 {
    let p = w + 1024;
    let len = readlit(path, w, p, 4096);
    return cat(dst, cap, end, p, trim(p,len));
}
fn battery(dst: u64, cap: u64, w: u64) -> u64 {
    let p = w + 1024;
    let prefix = lit(w, 480, 0, "/sys/class/power_supply");
    let mut end: u64 = 0;
    unsafe {
        let dir = opendir(w as *const u8);
        if dir as u64 == 0 { return 0; }
        while true {
            let entry = readdir(dir) as u64;
            if entry == 0 { break; }
            // glibc x86-64 struct dirent: d_name begins at offset 19.
            let name = entry + 19;
            if rb(name) == 46 { continue; }
            let mut path = byte(w, 480, prefix, 47);
            path = cat(w, 480, path, name, 255);
            lit(w, 480, path, "/uevent");
            let n = readpath(w, p, 4096);
            if n == 0 { continue; }
            let kind = field(p, n, "POWER_SUPPLY_TYPE", 61);
            if !same(kind.start, kind.len, "Battery") { continue; }
            let scope = field(p, n, "POWER_SUPPLY_SCOPE", 61);
            if same(scope.start, scope.len, "Device") { continue; }
            let charge = field(p, n, "POWER_SUPPLY_CAPACITY", 61);
            let pc = uint(charge.start, charge.len);
            if pc == ABSENT || pc > 100 { continue; }
            if end > 0 { end = lit(dst, cap, end, "; "); }
            end = num(dst, cap, end, pc);
            end = byte(dst, cap, end, 37);
            let status = field(p, n, "POWER_SUPPLY_STATUS", 61);
            if status.len > 0 {
                end = lit(dst, cap, end, " (");
                end = cat(dst, cap, end, status.start, status.len);
                end = byte(dst, cap, end, 41);
            }
        }
        closedir(dir);
    }
    return end;
}
fn board(dst: u64, cap: u64, w: u64) -> u64 {
    let n = file_append("/sys/class/dmi/id/board_name",w,dst,cap,0);
    if n == 0 { return file_append("/sys/class/dmi/id/board_vendor",w,dst,cap,0); }
    return n;
}
fn bios(dst: u64, cap: u64, w: u64) -> u64 {
    let mut n = file_append("/sys/class/dmi/id/bios_version",w,dst,cap,0);
    let p=w+1024;
    let bytes=readlit("/sys/class/dmi/id/bios_date",w,p,128);
    let length=trim(p,bytes);
    if length>0 {
        if n>0 { n=lit(dst,cap,n," ("); n=cat(dst,cap,n,p,length); return byte(dst,cap,n,41); }
        return cat(dst,cap,0,p,length);
    }
    return n;
}
fn loads(dst: u64, cap: u64, w: u64) -> u64 {
    let p=w+1024;
    let len=readlit("/proc/loadavg",w,p,512);
    let mut i:u64=0;
    let mut n:u64=0;
    for j in 0..3 {
        while i<len && rb(p+i)==32 { i+=1; }
        let start=i;
        while i<len && ((rb(p+i)>=48 && rb(p+i)<=57) || rb(p+i)==46) { i+=1; }
        if i==start { wb(dst,0); return 0; }
        if j>0 { n=lit(dst,cap,n,", "); }
        n=cat(dst,cap,n,p+start,i-start);
    }
    return n;
}
fn caches(dst: u64, cap: u64, w: u64) -> u64 {
    let p=w+1024;
    let mut n:u64=0;
    for i in 0..16 {
        let prefix=lit(w,256,0,"/sys/devices/system/cpu/cpu0/cache/index");
        let x=num(w,256,prefix,i);
        lit(w,256,x,"/level");
        let ln=readpath(w,p,64);
        let level=uint(p,ln);
        if level==ABSENT { continue; }
        lit(w,256,x,"/type");
        let tn=readpath(w,p,64);
        let ty=trim(p,tn);
        let d=same(p,ty,"Data");
        let ins=same(p,ty,"Instruction");
        lit(w,256,x,"/size");
        let sn=readpath(w,p,64);
        let v=uint(p,sn);
        if v==ABSENT || v==0 { continue; }
        let mut k=v;
        for idx in 0..sn { if rb(p+idx)==77 {k=v*1024;} }
        if n>0 {n=lit(dst,cap,n,", ");}
        n=lit(dst,cap,n,"L");
        n=num(dst,cap,n,level);
        if d {n=byte(dst,cap,n,100);} else if ins {n=byte(dst,cap,n,105);}
        n=byte(dst,cap,n,32);
        n=size(dst,cap,n,k);
    }
    return n;
}
fn chassis(dst: u64, cap: u64, w: u64) -> u64 {
    let p=w+1024;
    let len=readlit("/sys/class/dmi/id/chassis_type",w,p,64);
    let t=uint(p,len);
    if t==ABSENT || t==0 || t==2 {return 0;}
    if t==3 {return lit(dst,cap,0,"Desktop");}
    if t==4 {return lit(dst,cap,0,"Low-profile desktop");}
    if t==5 {return lit(dst,cap,0,"Pizza box");}
    if t==6 {return lit(dst,cap,0,"Mini tower");}
    if t==7 {return lit(dst,cap,0,"Tower");}
    if t==8 {return lit(dst,cap,0,"Portable");}
    if t==9 {return lit(dst,cap,0,"Laptop");}
    if t==10 {return lit(dst,cap,0,"Notebook");}
    if t==13 {return lit(dst,cap,0,"All in one");}
    if t==17 {return lit(dst,cap,0,"Main server chassis");}
    if t==23 {return lit(dst,cap,0,"Rack mount chassis");}
    if t==30 {return lit(dst,cap,0,"Tablet");}
    if t==31 {return lit(dst,cap,0,"Convertible");}
    if t==32 {return lit(dst,cap,0,"Detachable");}
    return num(dst,cap,lit(dst,cap,0,"SMBIOS chassis type "),t);
}
fn backlight(dst: u64, cap: u64, w: u64) -> u64 {
    let p=w+1024;
    let prefix=lit(w,480,0,"/sys/class/backlight");
    let mut n:u64=0;
    unsafe {
        let dir=opendir(w as *const u8);
        if dir as u64==0 {return 0;}
        while true {
            let ent=readdir(dir) as u64;
            if ent==0 {break;}
            let name=ent+19;
            if rb(name)==46 {continue;}
            let base=cat(w,480,byte(w,480,prefix,47),name,255);
            lit(w,480,base,"/max_brightness");
            let mn=readpath(w,p,128);
            let max=uint(p,mn);
            if max==ABSENT || max==0 {continue;}
            lit(w,480,base,"/actual_brightness");
            let mut bn=readpath(w,p,128);
            if bn==0 {lit(w,480,base,"/brightness"); bn=readpath(w,p,128);}
            let level=uint(p,bn);
            if level==ABSENT || level>max {continue;}
            if n>0 {n=lit(dst,cap,n,"; ");}
            n=cat(dst,cap,n,name,255);
            n=lit(dst,cap,n,": ");
            n=num(dst,cap,n,(level*100+max/2)/max);
            n=byte(dst,cap,n,37);
        }
        closedir(dir);
    }
    return n;
}
fn value(slot: u64, dst: u64, cap: u64) -> u64 {
    if dst == 0 || cap == 0 { return 0; }
    wb(dst, 0);
    let ptr = std::alloc_bytes(16384);
    unsafe {
        let w = ptr as u64;
        if w == 0 { return 0; }
        let mut n: u64 = 0;
        if slot == 0 { n = cpu(dst, cap, w); }
        else if slot == 1 { n = gpu(dst, cap, w); }
        else if slot == 2 { n = mem(dst, cap, w, false); }
        else if slot == 3 { n = mem(dst, cap, w, true); }
        else if slot == 4 { n = disk(dst, cap, w); }
        else if slot == 5 { n = battery(dst, cap, w); }
        else if slot == 6 { n = board(dst, cap, w); }
        else if slot == 7 { n = bios(dst, cap, w); }
        else if slot == 8 { n = loads(dst, cap, w); }
        else if slot == 9 { n = caches(dst, cap, w); }
        else if slot == 10 { n = chassis(dst, cap, w); }
        else if slot == 11 { n = backlight(dst, cap, w); }
        std::free_bytes(ptr, 16384);
        return n;
    }
}
