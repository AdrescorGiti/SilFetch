#!/usr/bin/env python3
"""Black-box against the ELF, with actual controlling pseudo-terminals. No runtime dependencies."""
import errno
import fcntl
import os
import pty
import re
import select
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest
from pathlib import Path
BIN = str(Path(sys.argv.pop()).resolve()) if len(sys.argv)>1 else str(Path(__file__).resolve().parents[1]/"build/silfetch")
ENTER=b"\x1b[?1049h"; RESTORE=b"\x1b[0m\x1b[?25h\x1b[?1049l"; HOME=b"\x1b[H"
SGR=re.compile(rb"\x1b\[[0-9;]*m")
MOVE=re.compile(rb"\x1b\[(\d+);(\d+)H")
def setsize(fd, size):
    fcntl.ioctl(fd,termios.TIOCSWINSZ,struct.pack("HHHH",*size,0,0))
def begin(args, size=(24,80), mono=False):
    pid, fd=pty.fork()
    if not pid:
        setsize(1,size)
        env={**os.environ,"TERM":"xterm-256color"}
        env.pop("NO_COLOR", None)
        if mono: env["NO_COLOR"]="1"
        os.execve(BIN,[BIN,*args],env)
    return pid,fd
def read_for(fd, duration, end=None):
    until=time.monotonic()+duration
    data=bytearray()
    while time.monotonic()<until:
        if not select.select([fd],[],[],max(0,until-time.monotonic()))[0]: break
        try: chunk=os.read(fd,65536)
        except OSError as exc:
            if exc.errno==errno.EIO: break
            raise
        if not chunk: break
        data.extend(chunk)
        if end is not None and end in data: break
    return bytes(data)
class Star(unittest.TestCase):
    def tearDown(self):
        if hasattr(self,"pid"):
            try: os.kill(self.pid,signal.SIGKILL)
            except ProcessLookupError: pass
            try: os.waitpid(self.pid,0)
            except ChildProcessError: pass
        if hasattr(self,"fd"): os.close(self.fd)
    def start(self,args,size=(24,80),mono=False):
        self.pid,self.fd=begin(args,size,mono)
    def ended(self,code):
        deadline=time.monotonic()+1
        while time.monotonic()<deadline:
            p,status=os.waitpid(self.pid,os.WNOHANG)
            if p:
                del self.pid
                self.assertTrue(os.WIFEXITED(status))
                self.assertEqual(os.waitstatus_to_exitcode(status),code)
                return
            time.sleep(.01)
        self.fail("process did not exit")
    def test_cli_catalog(self):
        raw=lambda *args:subprocess.check_output([BIN,*args],timeout=3)
        self.assertEqual(raw("--list-logos-raw").splitlines()[-1], b"Star of David")
        self.assertNotIn(b"Star of David",raw("--list-ai-logos"))
        self.assertIn(b"OpenAI",raw("--list-ai-logos"))
        self.assertIn(b"Kernel:",raw("-l","Magen David","-s","Kernel"))
        star=raw("-l","hexagram","--logo-only","--pipe")
        for args in (["--star-3d","--logo-only"],["-l","Star of David","--animate","--logo-only"],["--star-3d","--logo-only","--color","always"],["--star-3d","--logo-only","--pipe","false"]):
            self.assertEqual(raw(*args),star)
        self.assertNotIn(b"\x1b",star)
        self.assertGreater(len(star.splitlines()),5)
    def test_interactive_geom_ctrl_c(self):
        self.start(["--star-3d","--logo-only"])
        live=read_for(self.fd,.52)
        self.assertIn(ENTER,live)
        self.assertIn(b"\x1b[?25l",live)
        self.assertIn(b"38;2;",live)
        frames=live.split(HOME)[1:-1]
        self.assertGreaterEqual(len(frames),5)
        frames={MOVE.sub(b"\n",SGR.sub(b"",frame)).strip() for frame in frames}
        self.assertGreaterEqual(len(frames),4,"identical geometric masks after stripping colors")
        for frame in frames:
            self.assertRegex(frame,rb"\xe2[\xa0-\xa3][\x80-\xbf]")
        os.write(self.fd,b"\x03")
        self.assertIn(RESTORE,read_for(self.fd,1,end=RESTORE))
        self.ended(130)
    def test_resize_term_mono(self):
        self.start(["-l","star-of-david","--animate"],size=(50,144),mono=True)
        self.assertIn(ENTER,read_for(self.fd,.22))
        setsize(self.fd,(4,8))
        got=read_for(self.fd,.22).split(HOME)
        complete=got[-2];self.assertNotIn(b"38;2;",complete)
        positions=[tuple(map(int,m)) for m in MOVE.findall(complete)]
        self.assertTrue(positions)
        self.assertTrue(all(1<=y<=4 and 1<=x<=8 for y,x in positions))
        setsize(self.fd,(1,1));self.assertIn(HOME,read_for(self.fd,.14))
        os.kill(self.pid,signal.SIGTERM)
        self.assertIn(RESTORE,read_for(self.fd,1,end=RESTORE))
        self.ended(143)
    def test_live_summary_and_post_exit(self):
        self.start(["--logo","Star of David","--animate","-s","Kernel:OS"],size=(24,100))
        first=read_for(self.fd,.33)
        self.assertEqual(SGR.sub(b"",first).count(b"Kernel:"),1,"kernel once in right column")
        self.assertEqual(SGR.sub(b"",first).count(b"OS:"),1,"OS once in right column")
        region=MOVE.split(SGR.sub(b"",first))
        keypos=[int(region[i-1]) for i,t in enumerate(region) if b"Kernel:" in t or b"OS:" in t]
        self.assertTrue(all(p>=20 for p in keypos),keypos)
        self.assertEqual(len(keypos),2)
        more=read_for(self.fd,.42)
        self.assertNotIn(b"Kernel:",SGR.sub(b"",more))
        self.assertNotIn(b"OS:",SGR.sub(b"",more))
        self.assertNotIn(b"\x1b[2J",more)
        self.assertTrue(all(int(x)<min(keypos) for _,x in MOVE.findall(more)),"overwrote right column")
        self.assertGreaterEqual(len({MOVE.sub(b"",SGR.sub(b"",i)) for i in more.split(HOME)[1:-1]}),4)
        os.write(self.fd,b"\x03")
        done=read_for(self.fd,1)
        self.assertIn(RESTORE,done)
        self.assertIn(b"Kernel:",SGR.sub(b"",done.split(RESTORE,1)[1]))
        self.assertIn(b"OS:",SGR.sub(b"",done.split(RESTORE,1)[1]))
        self.ended(130)
    def test_config_and_narrow_layout(self):
        with tempfile.TemporaryDirectory() as home:
            cfg=Path(home)/"test.jsonc"
            cfg.write_text('{"logo":{"source":"Magen David"},"modules":[{"type":"Custom","key":"Test","format":"Привет 界界界界界界界界"},"Kernel"]}',encoding="utf-8")
            self.start(["--animate","--config",str(cfg)],size=(15,20),mono=True)
            first=read_for(self.fd,.26)
            self.assertIn(b"\x1b[6;1HTest: ",first,"first summary row follows star on narrow display")
            self.assertIn("Привет".encode(),first)
            self.assertIn(b"\x1b[7;1HKernel:",first)
            self.assertNotIn(b"38;2;",first)
            clipped=first.split(b"\x1b[6;1H",1)[1].split(b"\x1b",1)[0].decode("utf-8")
            self.assertLess(clipped.count("界"),8)
            setsize(self.fd,(24,100))
            post=read_for(self.fd,.20)
            self.assertIn(b"\x1b[1;36HTest:",post)
            self.assertIn(b"\x1b[2;36HKernel:",post)
            os.kill(self.pid,signal.SIGTERM)
            tail=read_for(self.fd,1)
            self.assertIn(RESTORE,tail)
            self.assertNotIn(b"Kernel:",tail.split(RESTORE,1)[1])
            self.ended(143)
    def test_explicit_pipe_on_terminal(self):
        self.start(["--star-3d","--pipe","-s","Kernel:OS"])
        plain=read_for(self.fd,.7)
        self.assertNotIn(b"\x1b",plain)
        self.assertIn(b"\xe2",plain)
        self.assertIn(b"Kernel:",plain)
        self.assertIn(b"OS:",plain)
        self.ended(0)
if __name__=="__main__": unittest.main(verbosity=2)
