#!/usr/bin/env python3
"""End-to-end acceptance for Linux SilFetch. No PyPI dependencies.
python3 tests/acceptance.py [--bin build/silfetch] [--full] [--oracle /usr/bin/fastfetch]
"""
import argparse
import errno
import hashlib
import json
import os
from pathlib import Path
import platform
import pty
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[1]
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
SGR = re.compile(r"\x1b\[[0-9:;]*m")
LABS = ROOT / "assets" / "labs"
VENDOR = "2.72.0"
FIXTURE = Path(__file__).with_name("fastfetch-2.72.0.json")
OPTIONS = None


def inventory(text):
    rows = []
    for line in text.split("Custom logos:", 1)[0].splitlines():
        m = re.match(r'^\s*(\d+)\)\s*(.*)$', line)
        if not m:
            continue
        if int(m[1]) != len(rows) + 1:
            raise ValueError(f"Inventory order: {line!r}")
        names = re.findall(r'"([^"]+)"', m[2])
        if not names:
            raise ValueError(f"No names: {line!r}")
        rows.append(names)
    return rows


def art(text):
    """Ignore terminal styling, trailing horizontal padding and outer blank lines, not graphic content."""
    lines = [line.rstrip(" \t") for line in ANSI.sub("", text).replace("\r\n","\n").split("\n")]
    while lines and not lines[-1]:
        lines.pop()
    while lines and not lines[0]:
        lines.pop(0)
    return "\n".join(lines)


def digest(text):
    return hashlib.sha256(art(text).encode()).hexdigest()


def artwork_table(text, rows):
    """Do not split on blank lines: some Fastfetch drawings include them."""
    lines = ANSI.sub("", text).splitlines()
    heads = [names[0] + ":" for names in rows]
    starts = []
    i = 0
    for head in heads:
        try:
            i = lines.index(head, i)
        except ValueError as error:
            raise ValueError(f"Missing --print-logos heading {head!r}") from error
        starts.append(i)
        i += 1
    starts.append(len(lines))
    return ["\n".join(lines[a+1:b]) for a,b in zip(starts,starts[1:])]


def oracle_art(executable, name, env=None):
    # Upstream --print-logos in non-TTY mode eats literal '$' in 26 records
    # (including Debian/Windows); use the normal selected built-in renderer instead.
    return subprocess.check_output([str(executable),"--config","none","--logo-type","builtin",
        "--logo",name,"--logo-position","top","--logo-padding","0","--pipe","false","-s","break"],
        encoding="utf-8", timeout=12, env=env, stdin=subprocess.DEVNULL)


def get(command, *args, env=None, cwd=None):
    return subprocess.run([str(command), *args], capture_output=True, text=True,
        encoding="utf-8", errors="strict", timeout=12, env=env, cwd=cwd, stdin=subprocess.DEVNULL)


class SilFetchAcceptance(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bin = Path(OPTIONS.bin).resolve()
        if not cls.bin.is_file():
            raise FileNotFoundError(f"{cls.bin} not found; run ./build.sh first")
        cls.temp = tempfile.TemporaryDirectory(prefix="silfetch-accept-")
        cls.addClassCleanup(cls.temp.cleanup)
        cls.env = {**os.environ, "HOME": cls.temp.name, "XDG_CONFIG_HOME": cls.temp.name, "LC_ALL":"C.UTF-8"}
        cls.env.pop("NO_COLOR", None)
        cls.fixture = json.loads(FIXTURE.read_text())
        cls.names = [r["names"] for r in cls.fixture["catalog"]]
        cls.symbols = [json.loads(p.read_text(encoding="utf-8")) for p in sorted((ROOT/"assets/symbols").glob("*.json"))]
        cls.labs = [json.loads(p.read_text(encoding="utf-8")) for p in sorted(LABS.glob("*.json"))]
        cls.oracle = str(Path(OPTIONS.oracle).resolve()) if OPTIONS.oracle else None

    def run_ok(self, *args, env=None, exe=None):
        res = get(exe or self.bin, *args, env=self.env if env is None else env, cwd=self.temp.name)
        self.assertEqual(res.returncode, 0, msg=f"{args!r}: exit {res.returncode}, {res.stderr[:250]!r}")
        return res.stdout

    def test_version_help_native_binary(self):
        self.assertEqual(self.bin.read_bytes()[:4], b"\x7fELF")
        self.assertRegex(self.run_ok("--version"), r"^SilFetch \d+\.\d+\.\d+ \(Silbón, x86_64-linux\)\n$")
        usage = self.run_ok("--help")
        self.assertIn("Usage: silfetch [options]", usage)
        for flag in ("--logo", "--list-logos", "--format", "--version"):
            self.assertIn(flag, usage)

    def test_basic_data_nondestructive(self):
        output = self.run_ok("--logo", "none", "-s", "OS:Kernel:CPU:Memory", "--color", "never")
        self.assertNotIn("\x1b",output)
        for label in ("OS","Kernel","CPU","Memory"):
            self.assertRegex(output,rf"(?im)^\s*{label}\s*:\s*\S")
        self.assertIn(platform.release(), output)
        fields = dict(line.split("=",1) for line in Path("/etc/os-release").read_text().splitlines() if "=" in line)
        ids = [fields.get(name,"").strip('"') for name in ("NAME","ID","PRETTY_NAME")]
        self.assertTrue(any(i.casefold() in output.casefold() for i in ids if i))
        self.assertFalse(any(x in output.lower() for x in ("nan%", "inf%")))
        default = self.run_ok()
        self.assertNotIn("\x1b",default,"Non-terminal stdout should be plain text by default")
        self.assertIn(platform.release(),default)

    def test_structure_and_json(self):
        data = json.loads(self.run_ok("--logo","Linux","--format","json","-s","Kernel:OS"))
        self.assertIsInstance(data,list)
        self.assertEqual([d["type"].lower() for d in data],["kernel","os"])
        self.assertIn(platform.release(), str(data[0]["result"]))
        self.assertTrue(data[1]["result"])
        self.assertEqual(str(data).count("\x1b"),0)

    def test_tty_color_policy_and_errors(self):
        args = ("--logo-only","--logo","Linux")
        colored = self.run_ok(*args,"--color","always")
        plain = self.run_ok(*args,"--color","never")
        self.assertRegex(colored,ANSI)
        self.assertNotIn("\x1b",plain)
        self.assertEqual(art(colored),art(plain))
        for bad in [("--not-a-silfetch-option",),("--logo","definitely-not-a-distro-X9w5"),("--logo",)]:
            with self.subTest(args=bad):
                res = get(self.bin,*bad,env=self.env,cwd=self.temp.name)
                self.assertEqual(res.returncode,2)
                self.assertTrue(res.stderr.strip())

    def test_real_tty_auto_and_no_color(self):
        # Exercise isatty(1), not just forced --color in a pipe. The short sample fits the PTY buffer.
        def output(env):
            master, slave = pty.openpty()
            try:
                child = subprocess.run([str(self.bin),"--logo-only","--logo","Linux"],env=env,
                    cwd=self.temp.name,stdin=subprocess.DEVNULL,stdout=slave,stderr=subprocess.PIPE,timeout=3)
                self.assertEqual(child.returncode,0,child.stderr)
                os.close(slave)
                slave = -1
                out = bytearray()
                while True:
                    try:
                        chunk = os.read(master,8192)
                    except OSError as exc:
                        if exc.errno != errno.EIO:
                            raise
                        break
                    if not chunk: break
                    out.extend(chunk)
                return out.decode("utf-8")
            finally:
                if slave >= 0: os.close(slave)
                os.close(master)
        env = {**self.env,"TERM":"xterm-256color"}
        tty_art = output(env)
        plain = output({**env,"NO_COLOR":"1"})
        self.assertRegex(tty_art,ANSI)
        self.assertNotIn("\x1b",plain)
        self.assertEqual(art(tty_art),art(plain))

    def test_builtin_names_exact_upstream(self):
        rows = inventory(self.run_ok("--list-logos"))
        self.assertEqual(rows[:544],self.names)
        self.assertEqual(rows[544:],[r["names"] for r in self.labs+self.symbols])
        self.assertEqual(len(rows),544 + len(self.labs) + len(self.symbols))
        self.assertEqual(sum(map(len,rows[:544])),648)
        self.assertEqual(len({name.casefold() for row in rows[:544] for name in row}),646)

    def test_catalog_drawings_all(self):
        names = inventory(self.run_ok("--list-logos"))
        actual = artwork_table(self.run_ok("--color","never","--print-logos"),names)
        self.assertGreaterEqual(len(actual),len(self.names))
        bad = [row["names"][0] for row,body in zip(self.fixture["catalog"],actual)
               if digest(body) != row["sha256_text"]]
        self.assertFalse(bad, f"{len(bad)} catalog artwork mismatches; first: {bad[:8]}")

    def test_natively_embedded_lab_assets(self):
        self.assertTrue(any(row["names"][0] == "OpenAI" for row in self.labs))
        taken = {name.casefold() for row in self.names for name in row}
        seen_art = set()
        display = self.run_ok("--print-logos","--color","never")
        rows = self.names + [r["names"] for r in self.labs+self.symbols]
        drawn = artwork_table(display,rows)
        for i, record in enumerate(self.labs):
            name = record["names"][0]
            with self.subTest(lab=name):
                ref = record["art"]
                source = urlparse(record["source"])
                self.assertEqual(source.scheme,"https")
                self.assertTrue(source.hostname and source.hostname != "localhost")
                self.assertFalse(ref.endswith("\n"),"Art asset must not have a trailing newline")
                visible = SGR.sub("",ref)
                self.assertNotRegex(visible,r"[\x00-\x09\x0b-\x1f\x7f]", "Only SGR controls are allowed")
                self.assertGreaterEqual(len(art(visible).splitlines()),3,"Expected a visible drawing")
                self.assertNotIn(digest(visible),seen_art,"Unrelated labs share identical art")
                seen_art.add(digest(visible))
                self.assertEqual(art(drawn[len(self.names)+i]),art(visible))
                for alias in record["names"]:
                    k = alias.casefold()
                    self.assertNotIn(k,taken,"Name collides with another catalog record")
                    taken.add(k)
                    for candidate in dict.fromkeys((alias,alias.swapcase()) if alias.isascii() else (alias,)):
                        self.assertEqual(self.run_ok("-l",candidate,"--logo-only","--pipe"),visible+"\n")
                colored = self.run_ok("-l",name,"--logo-only","--color","always")
                self.assertEqual(colored,ref+"\n")

    def test_openai_with_system_info_and_separate_codex(self):
        plain = self.run_ok("--logo","OpenAI","--logo-only","--color","never")
        lines = art(plain).splitlines()
        self.assertGreaterEqual(len(lines),5,"Expected an emblem, not just a wordmark")
        self.assertGreaterEqual(max(map(len,lines)),12,"Expected visible terminal art")
        self.assertNotIn("openai",plain.casefold(),"Logo-only must draw the emblem, not say its name")
        fetch = self.run_ok("-l","OpenAI","-s","Kernel","--pipe")
        self.assertIn(platform.release(),fetch)
        self.assertTrue(any(line.startswith(lines[0]) for line in fetch.splitlines()))
        self.assertNotEqual(art(self.run_ok("-l","Codex Linux","--logo-only","--pipe")),art(plain))
        codex = get(self.bin,"--logo","Codex","--logo-only",env=self.env,cwd=self.temp.name)
        self.assertEqual(codex.returncode,2,"OpenAI must not take over the unrelated Codex name")

    def test_select_names_and_aliases(self):
        checks = [(row["names"][0],row) for row in self.fixture["catalog"]
                  if row["names"][0] in ("Arch","Linux","Windows 8","CachyOS","Adélie","Crystal")]
        names_covered = {s.lower() for _,row in checks for s in row["names"]}
        self.assertIn("linux",names_covered)
        self.assertIn("cachyos", names_covered)
        for _,row in checks:
            for name in dict.fromkeys(row["names"]+[row["names"][0].swapcase()] if row["names"][0].isascii() else row["names"]):
                with self.subTest(name=name):
                    actual = self.run_ok("--logo",name,"--logo-only","--color","never")
                    self.assertEqual(digest(actual),row["sha256_text"])

    def test_no_runtime_fastfetch_in_path(self):
        # Runtime must still work from an unrelated cwd without the dev toolchain or Fastfetch in PATH.
        empty_path = str(Path(self.temp.name) / "empty-bin")
        detached = Path(self.temp.name) / "standalone-silfetch"
        shutil.copy2(self.bin,detached)
        val = self.run_ok("--logo","Linux","-s","Kernel",env={**self.env,"PATH":empty_path},exe=detached)
        self.assertIn(platform.release(),val)
        self.assertIn("#####",val)

    def test_jsonc_profile_and_cli_override(self):
        cfg = Path(self.temp.name) / "example.jsonc"
        cfg.write_text('''{
            // A static demo, deliberately not the machine's real OS
            "logo": {"source": "Debian",},
            "modules": [
                "Kernel",
                {"type":"Custom", "key":"Desk", "format":"Studio 7"},
                /* The key and format are literal, not evaluated. */
                {"type":"OS", "key":"System", "format":"Demo OS"},
            ],
        }''',encoding="utf-8")
        self.assertIn("Studio 7", self.run_ok("-c",str(cfg),"--logo","none"))
        profile = self.run_ok("--config",str(cfg),"--logo-only","--color","never")
        self.assertEqual(art(profile),art(self.run_ok("--logo","Debian","--logo-only","--color","never")))
        for args in [("--config",str(cfg),"--logo","Linux"),
                     ("--logo","Linux","--config",str(cfg))]:
            self.assertEqual(art(self.run_ok(*args,"--logo-only")),art(self.run_ok("--logo","Linux","--logo-only")))
        for args in [("-c",str(cfg),"-s","CPU"),("-s","CPU","-c",str(cfg))]:
            records = json.loads(self.run_ok(*args,"--format","json"))
            self.assertEqual([r["type"].casefold() for r in records],["cpu"])
        self.assertIn(platform.release(),self.run_ok("-c","none","-s","Kernel"))

    def test_jsonc_rejects_non_builtin_sources_and_command(self):
        cfg = Path(self.temp.name) / "unsupported.jsonc"
        external = Path(self.temp.name) / "local-art.ascii"
        external.write_text("NOT-A-BUILTIN-ARTWORK")
        examples = [{"modules":[{"type":"Command","text":"printf NONEXECUTABLE_MODULE"}]},
                    {"logo":{"source":str(external),"type":"file"}},
                    {"logo":{"source":"https://example.invalid/SilFetch.png","type":"kitty"}}]
        for contents in examples:
            with self.subTest(config=contents):
                cfg.write_text(json.dumps(contents))
                res=get(self.bin,"-c",str(cfg),env=self.env,cwd=self.temp.name)
                self.assertNotEqual(res.returncode,0,res.stdout[:1000])
                self.assertTrue(res.stderr.strip())
                self.assertNotIn("NONEXECUTABLE_MODULE",res.stdout)
                self.assertNotIn("NOT-A-BUILTIN-ARTWORK",res.stdout)

    def test_jsonc_bounded_and_invalid(self):
        cfg = Path(self.temp.name) / "bad.jsonc"
        for desc,body in [("invalid", '{"modules":["CPU",}'),
                          ("deep", '{"ignored":' + '['*2000 + '0' + ']'*2000 + '}'),
                          ("oversized", '{}' + ' '*(1024*1024))]:
            with self.subTest(case=desc):
                cfg.write_text(body)
                res = get(self.bin,"--config",str(cfg),env=self.env,cwd=self.temp.name)
                self.assertGreater(res.returncode,0, desc + ": must report error, not crash or succeed")
                self.assertTrue(res.stderr.strip())

    def test_exhaustive_name_lookup(self):
        if not OPTIONS.full:
            self.skipTest("use --full to test every upstream spelling on the runtime resolver")
        bad=[]
        for row in self.fixture["catalog"]:
            for name in dict.fromkeys(row["names"]):
                proc = get(self.bin,"--logo-only","--logo",name,"--color","never",env=self.env,cwd=self.temp.name)
                if proc.returncode or digest(proc.stdout) != row["sha256_text"]:
                    bad.append((name,proc.returncode))
        self.assertFalse(bad, f"{len(bad)} bad lookups; first: {bad[:10]}")

    def test_optional_live_oracle(self):
        if not self.oracle:
            self.skipTest("pass --oracle /path/to/fastfetch to verify pinned upstream hashes")
        ver = self.run_ok("--version",exe=self.oracle)
        self.assertRegex(ver,rf"(?<!\d){re.escape(VENDOR)}(?!\d)")
        names = inventory(self.run_ok("--config","none","--list-logos",exe=self.oracle))
        self.assertEqual(self.names,names)
        ref_art = [oracle_art(self.oracle,row[0],self.env) for row in names]
        self.assertEqual([digest(d) for d in ref_art],[r["sha256_text"] for r in self.fixture["catalog"]])
        if OPTIONS.full:
            # Extra line belongs to upstream's synthetic Break module, not logo art.
            mismatch=[]
            for ns, reference in zip(names, ref_art):
                selected=self.run_ok("--logo-only","--logo",ns[0],"--color","always")
                if selected != reference.removesuffix("\x1b[m\n"):
                    mismatch.append(ns[0])
            self.assertFalse(mismatch,f"{len(mismatch)} colored artworks differ: {mismatch[:8]}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--bin",default=str(ROOT / "build" / "silfetch"))
    ap.add_argument("--oracle",help=f"optional path to unmodified Fastfetch {VENDOR}")
    ap.add_argument("--full",action="store_true",help="exercise every distinct upstream logo spelling")
    OPTIONS=ap.parse_args()
    unittest.main(argv=[sys.argv[0]],verbosity=2)
