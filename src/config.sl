// Read explicitly selected local JSONC data, never commands or network resources.
// Parser state is private to this short-lived, single-threaded CLI.
import std;
import core;
extern "C" fn open(path:u64, flags:i32)->i32;
extern "C" fn read(fd:i32, buf:u64, n:u64)->i64;
extern "C" fn close(fd:i32)->i32;
extern "C" fn fstat(fd:i32, buf:u64)->i32;
static mut source:u64=0;
static mut at:u64=0;
static mut total:u64=0;
static mut arena:u64=0;
static mut used:u64=0;
static mut records:u64=0;
static mut nrecords:i32=-1;
static mut selected:u64=0;
static mut bad:bool=false;
const LIMIT:u64=262144;
fn oct(p:u64)->u8 {unsafe{return *(p as *const u8);}}
fn save(p:u64,b:u8)->i32 {unsafe{*(p as *mut u8)=b;} return 0;}
fn alloc(n:u64)->u64 {unsafe {return std::alloc_bytes(n) as u64;}}
fn fail()->i32 {unsafe{bad=true;}return -1;}
fn current()->u8 {unsafe {if at<total{return oct(source+at);}}return 0;}
fn advance()->i32 {unsafe {if at<total {at+=1;return 0;}}return fail();}
fn peek2()->u8 {unsafe {if at+1<total {return oct(source+at+1);}}return 0;}
fn whitespace()->i32 {
 while true {
  let b=current();if b==32 || b==9 || b==10 || b==13 {advance();}
  else if b==47 && peek2()==47 {advance();advance();while current()!=0 && current()!=10 {advance();}}
  else if b==47 && peek2()==42 {advance();advance();
    while current()!=0 && !(current()==42 && peek2()==47) {advance();}
    if current()==0 {return fail();}advance();advance();
  } else {break;}
 }
 return 0;
}
fn append(b:u8)->i32 {unsafe {if used>=524288 {return fail();}save(arena+used,b);used+=1;}return 0;}
fn length(p:u64)->u64 {if p==0 {return 0;}let mut n:u64=0;while n<LIMIT && oct(p+n)!=0 {n+=1;}return n;}
fn matches(p:u64,s:str)->bool {if p==0 {return false;}return crate::same(p,length(p),s);}
fn hex4()->u32 {
 let mut n:u32=0;
 for i in 0..4 {let b=current();let mut v:u8=0;if b>=48 && b<=57 {v=b-48;}else if b>=97 && b<=102 {v=b-87;}else if b>=65 && b<=70 {v=b-55;}else{fail();return 0;}n=n*16+(v as u32);advance();}
 return n;
}
fn codepoint(cp:u32)->i32 {
 if cp==0 || cp>1114111 || (cp>=55296 && cp<=57343) {return fail();}
 if cp<128 {return append(cp as u8);}
 if cp<2048 {append((192|(cp>>6)) as u8);}
 else if cp<65536 {append((224|(cp>>12)) as u8);append((128|((cp>>6)&63)) as u8);}
 else {append((240|(cp>>18)) as u8);append((128|((cp>>12)&63)) as u8);append((128|((cp>>6)&63)) as u8);}
 return append((128|(cp&63)) as u8);
}
fn string()->u64 {
 whitespace();if current()!=34 {fail();return 0;}advance();
 unsafe {
 let start=arena+used;
 while !bad && current()!=34 {
  let b=current();if b<32 {fail();return 0;}advance();
  if b!=92 {append(b);}else{
   let c=current();advance();
   if c==34 || c==47 || c==92 {append(c);}
   else if c==98 {append(8);}else if c==102 {append(12);}else if c==110 {append(10);}else if c==114 {append(13);}else if c==116 {append(9);}
   else if c==117 {let mut cp=hex4();
    if cp>=55296 && cp<=56319 {
      if current()!=92 || peek2()!=117 {fail();return 0;} advance();advance();let low=hex4();
      if low<56320 || low>57343 {fail();return 0;}cp=65536+(cp-55296)*1024+low-56320;
    }
    codepoint(cp);
   }else {fail();return 0;}
  }
 }
 if bad || current()!=34 {fail();return 0;}advance();append(0);return start;
 }
}
fn expect(b:u8)->bool {whitespace();if current()!=b {fail();return false;}advance();return true;}
fn after(stop:u8)->i32 {
 whitespace();if current()==stop {advance();return 0;}
 if current()!=44 {return fail();}advance();whitespace();if current()==stop {advance();return 0;}return 1;
}
fn literal(s:str)->i32 {for i in 0..core::len(s) {if current()!=core::byte_at(s,i){return fail();}advance();}return 0;}
fn digit()->bool {let b=current();return b>=48 && b<=57;}
fn number()->i32 {
 if current()==45 {advance();}
 if current()==48 {advance();}else if current()>=49 && current()<=57 {while digit() {advance();}}else{return fail();}
 if current()==46 {advance();if !digit() {return fail();}while digit() {advance();}}
 if current()==69 || current()==101 {advance();if current()==43 || current()==45 {advance();}if !digit(){return fail();}while digit(){advance();}}
 return 0;
}
fn skip(depth:i32)->i32 {
 if depth>32 {return fail();}whitespace();let b=current();
 if b==34 {string();unsafe{if bad {return -1;}}return 0;}
 if b==123 || b==91 {
  let mut stop:u8=125;if b==91{stop=93;}advance();whitespace();
  if current()==stop {advance();return 0;}
  while true {
   if b==123 {string();if !expect(58) {return -1;}}
   if skip(depth+1)<0 {return -1;}
   let a=after(stop);if a<=0 {return a;}
  }return fail();
 }
 if b==116 {return literal("true");}if b==102 {return literal("false");}if b==110 {return literal("null");}
 return number();
}
fn add(t:u64,key:u64,fmt:u64)->i32 {
 if t==0 {return fail();}
 let id=crate::findmod(t,length(t));
 if matches(t,"command") {return -3;}
 if id<0 {return -4;}
 if id==34 && fmt==0 {return -5;}
 if fmt!=0 {for i in 0..length(fmt) {let b=oct(fmt+i);if b==123 || b==125 {return -5;}}}
 unsafe {
  if nrecords<0 || nrecords>=1024 {return fail();}
  let row=records+(nrecords as u64)*24;
  *(row as *mut u64)=id as u64;*((row+8) as *mut u64)=key;*((row+16) as *mut u64)=fmt;
  nrecords+=1;
 }
 return 0;
}
fn module_item()->i32 {
 whitespace();if current()==34 {return add(string(),0,0);}
 if !expect(123) {return -1;}let mut t:u64=0;let mut key:u64=0;let mut fmt:u64=0;
 while true {
  let k=string();if !expect(58) {return -1;}
  if matches(k,"type"){t=string();}
  else if matches(k,"key"){key=string();}
  else if matches(k,"format"){fmt=string();}
  else if skip(1)<0 {return -1;}
  let a=after(125);if a<0{return -1;}if a==0{break;}
 }
 return add(t,key,fmt);
}
fn modules()->i32 {
 if !expect(91){return -1;}unsafe {nrecords=0;}whitespace();if current()==93{advance();return 0;}
 while true {let r=module_item();if r<0{return r;}let a=after(93);if a<=0{return a;}}
 return fail();
}
fn logo()->i32 {
 whitespace();if current()==34 {unsafe{selected=string();}return 0;}
 if !expect(123){return -1;}whitespace();if current()==125{advance();return 0;}
 let mut t:u64=0;let mut s:u64=0;
 while true {
  let k=string();if !expect(58){return -1;}
  if matches(k,"type"){t=string();}else if matches(k,"source"){s=string();}else if skip(1)<0{return -1;}
  let a=after(125);if a<0{return -1;}if a==0{break;}
 }
 if t!=0 && !matches(t,"auto") && !matches(t,"builtin") && !matches(t,"none") {return -6;}
 unsafe{if matches(t,"none"){selected=t;}else{selected=s;}}return 0;
}
fn parse()->i32 {
 if !expect(123){return -1;}whitespace();
 if current()==125{advance();}else{
  while true {
   let k=string();if !expect(58){return -1;}let mut r:i32=0;
   if matches(k,"modules"){r=modules();}else if matches(k,"logo"){r=logo();}else{r=skip(1);}
   if r<0{return r;}let a=after(125);if a<0{return -1;}if a==0{break;}
  }
 }
 whitespace();unsafe{if bad || at!=total{return -1;}}return 0;
}
fn load(path:u64)->i32 {
 // Only local regular files <=256 KiB. O_NONBLOCK avoids blocking on FIFOs.
 unsafe{
  source=alloc(LIMIT+1);arena=alloc(524288);records=alloc(24576);let statbuf=alloc(256);
  if source==0 || arena==0 || records==0 || statbuf==0 {return -2;}
  let fd=open(path,2048);if fd<0{return -2;}
  if fstat(fd,statbuf)!=0 {close(fd);return -2;}
  let mode=*((statbuf+24) as *const u32);if (mode&61440)!=32768 {close(fd);return -2;}
  let size=*((statbuf+48) as *const i64);if size<0 || (size as u64)>LIMIT {close(fd);return -2;}
  while total<LIMIT+1 {let r=read(fd,source+total,LIMIT+1-total);if r<0{close(fd);return -2;}if r==0{break;}total+=r as u64;}
  close(fd);if total>LIMIT {return -2;}
 }
 return parse();
}
fn count()->i32 {unsafe{return nrecords;}}
fn logo_name()->u64 {unsafe{return selected;}}
fn field(row:u64,field:u64)->u64 {
 unsafe {if nrecords<0 || row>=(nrecords as u64) || field>2 {return 0;}return *((records+24*row+field*8) as *const u64);}
}
