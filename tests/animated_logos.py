#!/usr/bin/env python3
"""Black-box 3D/TTY contract. Run animated_logos.py --bin ./build/silfetch [--all].

--all renders every catalogue entry at three angles and opens a real TTY for
each canonical name. The short mode still checks several unrelated families.
The speed sample measures the ELF and a headless PTY, not a terminal emulator.
"""
import argparse
import contextlib
import errno
import fcntl
import json
import os
from pathlib import Path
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

from acceptance import inventory

ROOT = Path(__file__).resolve().parents[1]
ENTER = b"\x1b[?1049h"
LEAVE = b"\x1b[?1049l"
HOME = b"\x1b[H"
MOVE = re.compile(rb"\x1b\[(\d+);(\d+)H")
SGR = re.compile(rb"\x1b\[[0-9:;]*m")
RGB = re.compile(rb"\x1b\[38;2;(\d+);(\d+);(\d+)m")
SAMPLES = ["CachyOS", "Windows 10", "Debian", "arch_small", "Adélie",
           "SteamDeck_small", "OpenAI", "Star of David"]
OPTIONS = None


def size(fd, rows, cols):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


def raw_shape(frame):
    """Keep all eight subpixel bits; colors, cursor locations, borders are not evidence of motion."""
    return tuple(c if 0x2800 <= c <= 0x28ff else 32
                 for c in map(ord, SGR.sub(b"", MOVE.sub(b"", frame)).decode("utf-8").strip()))


def ink(raw):
    """Bounding box of occupied braille dots, not width of a padded canvas."""
    cells = set()
    for y, line in enumerate(SGR.sub(b"", raw).decode("utf-8").splitlines()):
        for x, ch in enumerate(line):
            if 0x2801 <= ord(ch) <= 0x28ff:
                bits = ord(ch) - 0x2800
                for bit, (dx, dy) in enumerate(((0,0),(0,1),(0,2),(1,0),(1,1),(1,2),(0,3),(1,3))):
                    if bits & (1 << bit):
                        cells.add((x*2+dx, y*4+dy))
    return cells


def controlling_tty():
    os.setsid()
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


class Terminal:
    def __init__(self, binary, args, env, geometry):
        self.master, self.slave = pty.openpty()
        size(self.slave, *geometry)
        self.before = termios.tcgetattr(self.slave)
        self.proc = subprocess.Popen([binary, *args], env=env, stdin=self.slave,
                                     stdout=self.slave, stderr=self.slave,
                                     preexec_fn=controlling_tty)

    def read(self, seconds, until=None):
        end = time.monotonic() + seconds
        out = bytearray()
        while time.monotonic() < end:
            if until and until in out:
                break
            if self.proc.poll() is not None:
                # Parent owns the slave for post-exit tcgetattr. Its fd will not signal EOF.
                if not select.select([self.master], [], [], 0)[0]:
                    break
            if not select.select([self.master], [], [], min(.025, max(0, end-time.monotonic())))[0]:
                continue
            try:
                out.extend(os.read(self.master, 65536))
            except OSError as exc:
                if exc.errno == errno.EIO:
                    break
                raise
        return bytes(out)

    def close(self):
        if self.proc.poll() is None:
            # The shell integration test may have a child still using this PTY.
            try:
                os.killpg(self.proc.pid,signal.SIGKILL)
            except ProcessLookupError:
                pass
            self.proc.wait(timeout=2)
        os.close(self.master)
        os.close(self.slave)


class AnimatedLogos(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binary = str(Path(OPTIONS.bin).resolve())
        cls.home = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.home.cleanup)
        cls.env = {**os.environ, "HOME":cls.home.name, "XDG_CONFIG_HOME":cls.home.name,
                   "TERM":"xterm-256color", "LC_ALL":"C.UTF-8"}
        cls.env.pop("NO_COLOR", None)

    def run_cli(self, *args):
        return subprocess.check_output([self.binary,*args], env=self.env, timeout=4,
                                       stdin=subprocess.DEVNULL)

    @contextlib.contextmanager
    def tty(self, *args, geometry=(24,100), **env):
        t = Terminal(self.binary, args, {**self.env, **env}, geometry)
        try:
            yield t
        finally:
            t.close()

    def end(self, t, key=b"q", signo=None):
        if signo:
            os.kill(t.proc.pid, signo)
        else:
            os.write(t.master, key)
        tail = t.read(2)
        self.assertEqual(t.proc.poll(), 128+signo if signo else 0, "did not exit cleanly")
        self.assertIn(b"\x1b[?25h", tail, "cursor not restored")
        self.assertIn(LEAVE, tail, "normal screen not restored")
        self.assertEqual(t.before, termios.tcgetattr(t.slave), "keyboard/TTY settings leaked")
        self.assertNotIn(HOME, tail.split(LEAVE,1)[1], "redraw after returning to original screen")
        return tail.split(LEAVE,1)[1]

    def test_01_default_keyboard_exit_and_prompt(self):
        for args, key in (([],b"q"),(["-l","Windows 10"],b"\r")):
            with self.subTest(args=args), self.tty(*args, "-s","Kernel:OS") as t:
                initial = t.read(1.5,until=HOME)
                self.assertIn(ENTER, initial, "interactive fetching did not start animation")
                self.assertIn(b"Kernel:", SGR.sub(b"",initial))
                self.assertIn(b"OS:", SGR.sub(b"",initial))
                sample = t.read(.48)
                completed = sample.split(HOME)[1:-1]
                self.assertGreaterEqual(len(completed),4)
                masks = {raw_shape(f) for f in completed}
                self.assertGreaterEqual(len(masks),3, "only color/time changed, not the projected mask")
                self.assertFalse(any(b"Kernel:" in f for f in completed), "summary redrawn every frame")
                final = self.end(t,key)
                self.assertIn(b"Kernel:",SGR.sub(b"",final), "no static fetch in scrollback")

    def test_02_projection(self):
        rows = inventory(self.run_cli("--list-logos").decode())
        aliases = {row[0]:row[1:] for row in rows}
        self.assertEqual(len(rows),570)
        names = [r[0] for r in rows] if OPTIONS.all else SAMPLES
        signatures, narrow = set(), 0
        size_range = []
        for name in names:
            with self.subTest(logo=name):
                frames = [self.run_cli("-l",name,"--logo-only","--frame-3d",str(a),"--color","never")
                          for a in (0,36,90)]
                if OPTIONS.all:
                    for alias in aliases[name]:
                        self.assertEqual(frames[1],self.run_cli("-l",alias,"--logo-only","--frame-3d","36","--color","never"),alias)
                self.assertFalse(any(b"\x1b" in f for f in frames), "headless frames contain controls")
                masks = [ink(f) for f in frames]
                self.assertTrue(all(masks), "empty projected logo")
                self.assertEqual(len({frozenset(m) for m in masks}),3,
                                 "front, oblique and edge-on geometry should differ")
                widths = [max(x for x,y in m)-min(x for x,y in m)+1 for m in masks]
                if widths[2] < widths[0]*.75:
                    narrow += 1
                signatures.add(frozenset(masks[0]))
                size_range.append(len(masks[0]))
        # Distinct static assets occasionally share shapes; never accept a single generic spinning icon.
        self.assertGreaterEqual(len(signatures), max(3,len(names)//2))
        self.assertGreaterEqual(narrow, max(3, len(names)*3//4), "expected narrower edge-on projections")
        print(f"Projection: {len(names)} logos × 3 angles; {len(signatures)} front masks; "
              f"{narrow} narrow edge-on; {min(size_range)}–{max(size_range)} front dots.",flush=True)

    def test_03_ansi_alias_and_no_color(self):
        def frame(name):
            return self.run_cli("-l",name,"--logo-only","--frame-3d","36","--color","always")
        self.assertEqual(frame("Windows 10"),frame("Windows 8"))
        self.assertEqual(frame("Adélie"),frame("Adelie"))
        palettes = {}
        for name in ("Debian", "Windows 10","OpenAI","Star of David"):
            colors = set(RGB.findall(frame(name)))
            self.assertTrue(colors, "3D logo has no RGB shades: "+name)
            palettes[name] = colors
        self.assertNotEqual(palettes["Debian"],palettes["Star of David"])
        with self.tty("-l","OpenAI","--logo-only", NO_COLOR="1") as t:
            out = t.read(.3)
            self.assertIn(ENTER,out)
            self.assertNotIn(b"38;2;",out)
            self.assertGreater(len({raw_shape(f) for f in out.split(HOME)[1:-1]}),1)
            self.end(t)

    def test_04_resize_and_signal_cleanup(self):
        with self.tty("-l","macOS","-s","Kernel:OS") as t:
            self.assertIn(ENTER,t.read(1.5,until=HOME))
            for h,w in ((6,10),(1,1),(32,128)):
                size(t.slave,h,w)
                data=t.read(.18)
                frames=data.split(HOME)
                self.assertGreaterEqual(len(frames),3)
                positions=[tuple(map(int,p)) for p in MOVE.findall(frames[-2])]
                self.assertTrue(all(1<=y<=h and 1<=x<=w for y,x in positions))
                if w>1:
                    self.assertTrue(positions)
                if w==128:
                    self.assertIn(b"Kernel:",SGR.sub(b"",data))
            self.end(t,signo=signal.SIGTERM)

    def test_05_static_paths(self):
        name="CachyOS"
        static=self.run_cli("-l", name, "--logo-only")
        self.assertEqual(static,self.run_cli("-l",name,"--logo-only","--static"))
        self.assertEqual(static,self.run_cli("-l", name, "--logo-only","--animate"))
        self.assertTrue(static.strip())
        for args in (("-l",name,"--static","--color","never","--logo-only"),
                     ("-l",name,"--pipe","--logo-only"),("-l","none","-s","Kernel"),
                     ("--list-logos-raw",),("-l",name,"--format","json","-s","Kernel")):
            with self.subTest(args=args), self.tty(*args) as t:
                output=t.read(1)
                self.assertEqual(t.proc.poll(),0)
                self.assertNotIn(ENTER,output)
                self.assertNotIn(HOME,output)
                if "--logo-only" in args:
                    self.assertEqual(output.replace(b"\r\n",b"\n"),static)
                if "json" in args:
                    self.assertEqual(json.loads(output)[0]["type"].lower(),"kernel")

    def test_06_catalog_interactive(self):
        rows = inventory(self.run_cli("--list-logos").decode())
        names = [row[0] for row in rows] if OPTIONS.all else SAMPLES
        for name in names:
            with self.subTest(logo=name),self.tty("-l",name,"--logo-only") as t:
                started = t.read(1.5,until=HOME)
                self.assertIn(ENTER,started)
                if not re.search(rb"\xe2[\xa0-\xa3][\x80-\xbf]",started):
                    started += t.read(.18)
                self.assertRegex(started,rb"\xe2[\xa0-\xa3][\x80-\xbf]")
                self.end(t)
        print(f"Real controlling PTY: {len(names)} selectable logos entered 3D, drew ink and exited.",flush=True)

    def test_07_pacing(self):
        with self.tty("-l","CachyOS","--logo-only") as t:
            self.assertIn(ENTER,t.read(2,until=HOME))
            def cpu():
                stat=Path(f"/proc/{t.proc.pid}/stat").read_text().rsplit(")",1)[1].split()
                return (int(stat[11])+int(stat[12]))/os.sysconf("SC_CLK_TCK")
            t.read(.2)
            start=time.monotonic()
            initial=cpu()
            sample=t.read(2)
            final=cpu()
            dt=time.monotonic()-start
            fps=sample.count(HOME)/dt
            cpu_pct=(final-initial)*100/dt
            print(f"PTY throughput: {fps:.1f} frames/s, {cpu_pct:.1f}% of one CPU, "
                  f"{len(sample)/dt/1024:.0f} KiB/s @100x24, CachyOS, {dt:.2f}s.",flush=True)
            self.assertGreaterEqual(fps,8, "unusable animation")
            self.assertLess(fps,80,"unpaced redraw")
            self.end(t)


    def test_08_shell_gets_keyboard_back(self):
        # A real parent shell waits for SilFetch and then accepts the next line
        # from the same TTY. It must receive neither stray 'q' nor animation.
        shell = Terminal("/bin/sh", ["-c",
            '"$1" -l Debian -s Kernel; code=$?; printf "AFTER_FETCH_%d> " "$code"; '
            'IFS= read -r reply; printf "SHELL_READ:[%s]\\n" "$reply"',
            "sh", self.binary], self.env, (24,100))
        try:
            self.assertIn(ENTER,shell.read(1.5,until=HOME))
            os.write(shell.master,b"q")
            out=shell.read(1.5,until=b"AFTER_FETCH_0> ")
            self.assertIn(b"AFTER_FETCH_0> ",out)
            self.assertIn(LEAVE,out)
            self.assertEqual(shell.before,termios.tcgetattr(shell.slave))
            os.write(shell.master,b"still-usable\n")
            rest=shell.read(1.5)
            self.assertIn(b"SHELL_READ:[still-usable]",rest)
            self.assertNotIn(HOME,rest)
            self.assertEqual(shell.proc.poll(),0)
        finally:
            shell.close()


if __name__ == "__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--bin", default=ROOT/"build/silfetch",type=Path)
    parser.add_argument("--all",action="store_true",help="exercise every catalog entry")
    OPTIONS, rest=parser.parse_known_args()
    unittest.main(argv=[sys.argv[0], *rest],verbosity=2)
