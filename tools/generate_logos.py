#!/usr/bin/env python3
"""Regenerate embedded Silbón logo tables. No Fastfetch needed at build/install/run time."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unicodedata

ROOT = Path(__file__).resolve().parents[1]
VERSION = "2.72.0"
RELEASE = f"https://github.com/fastfetch-cli/fastfetch/releases/tag/{VERSION}"
DATA = ROOT / f"assets/fastfetch-{VERSION}-logos.json"
LABS = ROOT / "assets/labs"
TARGET = ROOT / "src/logos.sl"
BRANCH_SIZE = 16
SGR = re.compile("\x1b" + r"\[[0-9:;]*m")


def width(line):
    chars = SGR.sub("", line)
    if any(ord(c) < 32 or 127 <= ord(c) < 160 for c in chars):
        raise ValueError(f"non-SGR terminal control in logo: {chars!r}")
    return sum(0 if unicodedata.combining(c) or unicodedata.category(c) in ("Cf", "Mn", "Me")
               else 2 if unicodedata.east_asian_width(c) in ("F", "W")
               else 1 for c in chars)


def capture(exe):
    # No personal config, custom logos, application data or terminal query.
    with tempfile.TemporaryDirectory(prefix="silfetch-logo-import-") as home:
        env = dict(HOME=home, XDG_CONFIG_HOME=home, XDG_DATA_HOME=home,
                   LC_ALL="C.UTF-8", LANG="C.UTF-8", TERM="xterm-256color",
                   PATH=os.defpath)
        def run(*args):
            return subprocess.check_output([exe, *args], env=env, timeout=10).decode("utf-8")
        banner = run("--version").split()
        if len(banner) < 2 or banner[:2] != ["fastfetch", VERSION]:
            raise ValueError(f"expected Fastfetch {VERSION}, got {banner!r}")
        inventory = run("--config", "none", "--list-logos").partition("Custom logos:")[0]
        entries = []
        for line in inventory.splitlines():
            m = re.fullmatch(r'(\d+)\)\s+((?:"[^"]+"\s*)+)', line)
            if not m:
                if line.strip() not in ("", "Builtin logos:"):
                    raise ValueError(f"unrecognized inventory line {line!r}")
                continue
            if int(m[1]) != len(entries) + 1:
                raise ValueError("nonconsecutive built-in logo inventory")
            names = re.findall(r'"([^"]+)"', m[2])
            if any("|" in n for n in names):
                raise ValueError("name conflicts with RFCL alias separator")
            art = run("--config", "none", "--logo-type", "builtin", "--logo", names[0],
                      "--logo-position", "top", "--logo-padding", "0",
                      "--pipe", "false", "-s", "break")
            # One break module follows the top logo; keep all original art and SGR.
            if not art.endswith("\n\x1b[m\n"):
                raise ValueError(f"unexpected logo termination: {names[0]} {art[-40:]!r}")
            art = art.removesuffix("\n\x1b[m\n")
            if not SGR.sub("", art).strip():
                raise ValueError(f"empty artwork: {names[0]}")
            for row in art.split("\n"):
                width(row)
            entries.append({"names": names, "art": art})
    if len(entries) != 544:
        raise ValueError(f"expected 544 built-in records, found {len(entries)}")
    return {"version": VERSION, "release": RELEASE, "logos": entries}


def full_catalog(data):
    """Keep the upstream snapshot immutable; append local assets in filename order."""
    logos = data["logos"]
    occupied = {n.casefold() for entry in logos for n in entry["names"]}
    additions = []
    lab_files = sorted(LABS.glob("*.json"))
    for path in [*lab_files, *sorted((ROOT / "assets/symbols").glob("*.json"))]:
        entry = json.loads(path.read_text(encoding="utf-8"))
        names, art, source = (entry.get(key) for key in ("names", "art", "source"))
        if not isinstance(source, str) or not re.fullmatch(r"https://[^\s]+", source):
            raise ValueError(f"{path}: specify an official HTTPS source")
        if not isinstance(names, list) or not names:
            raise ValueError(f"{path}: expected at least one name")
        for name in names:
            if (not isinstance(name, str) or not name or name != name.strip()
                    or any(not 32 <= ord(c) <= 126 or c in '|"'
                           for c in name)):
                raise ValueError(f"{path}: expected a printable ASCII name without | or double quotes")
            key = name.casefold()
            if key in occupied:
                raise ValueError(f"{path}: duplicate case-insensitive lookup name {name!r}")
            occupied.add(key)
        if not isinstance(art, str) or art.endswith("\n") or not SGR.sub("", art).strip():
            raise ValueError(f"{path}: expected nonempty UTF-8 artwork without trailing newline")
        for line in art.split("\n"):
            width(line)
        additions.append(entry)
    return {**data, "logos": [*logos, *additions], "upstream_count": len(logos), "lab_count": len(lab_files)}


def quote(s):
    # RFCL 0.2.0 does not recognize \xNN in a string; raw UTF-8 and SGR
    # introducers are intentional. All input control bytes are checked above.
    return '"' + (s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')) + '"'


def dispatch(fn, ret, values, default):
    # Small leaf functions keep RFCL optimizer/linker blocks modest.
    chunks = []
    for i in range(0, len(values), BRANCH_SIZE):
        code = [f"fn {fn}_{i}(id: u64) -> {ret} {{"]
        for j, value in enumerate(values[i:i + BRANCH_SIZE]):
            code.append(f"    if id == {i+j} {{ return {value}; }}")
        chunks.append("\n".join([*code, f"    return {default};", "}"]))
    root = [f"fn {fn}(id: u64) -> {ret} {{"]
    for i in range(0, len(values), BRANCH_SIZE):
        root.append(f"    if id < {min(i + BRANCH_SIZE, len(values))} {{ return {fn}_{i}(id); }}")
    return "\n\n".join([*chunks, "\n".join([*root, f"    return {default};", "}"])])


def render(data):
    logos = data["logos"]
    return "\n\n".join((
        "// Generated upstream and local logo assets. See assets/LOGOS.md.\nimport core;",
        f"fn count() -> u64 {{ return {len(logos)}; }}",
        f"fn upstream_count() -> u64 {{ return {data['upstream_count']}; }}",
        f"fn lab_count() -> u64 {{ return {data['lab_count']}; }}",
        dispatch("name", "str", [quote(e["names"][0]) for e in logos], '""'),
        dispatch("aliases", "str", [quote("|".join(e["names"])) for e in logos], '""'),
        dispatch("width", "u64", [str(max(width(l) for l in e["art"].split("\n"))) for e in logos], "0"),
        dispatch("art", "str", [quote(e["art"]) for e in logos], '""'),
        """fn fold(ch: u8) -> u8 {
    if ch >= 65 && ch <= 90 { return ch + 32; }
    return ch;
}

// The caller supplies addr and len from a live argv or owned UTF-8 buffer.
fn find(addr: u64, len: u64) -> i32 {
    if addr == 0 || len == 0 { return -1; }
    for id in 0..count() {
        let options = aliases(id);
        let total = core::len(options);
        let mut pos: u64 = 0;
        while pos < total {
            let start = pos;
            while pos < total && core::byte_at(options, pos) != 124 { pos += 1; }
            if pos - start == len {
                let mut j: u64 = 0;
                while j < len {
                    let mut other: u8 = 0;
                    unsafe { other = *((addr + j) as *const u8); }
                    if fold(core::byte_at(options, start+j)) != fold(other) { break; }
                    j += 1;
                }
                if j == len { return id as i32; }
            }
            pos += 1;
        }
    }
    return -1;
}
"""))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--capture", metavar="FASTFETCH", help="refresh snapshot from pinned local reference binary")
    p.add_argument("--check", action="store_true", help="compare rather than writing")
    args = p.parse_args()
    if args.capture:
        d = capture(args.capture)
        raw = json.dumps(d, ensure_ascii=False, separators=(",", ":")) + "\n"
        if args.check:
            if DATA.read_text() != raw:
                raise SystemExit(f"catalog differs from {args.capture}")
        else:
            DATA.write_text(raw)
    else:
        d = json.loads(DATA.read_text())
    catalog = full_catalog(d)
    result = render(catalog)
    if args.check:
        if TARGET.read_text() != result:
            raise SystemExit("src/logos.sl differs; regenerate with tools/generate_logos.py")
    else:
        TARGET.write_text(result)
    names = [n for e in catalog["logos"] for n in e["names"]]
    total = len(catalog["logos"])
    base = len(d["logos"])
    print(f'{total} built-in records ({base} Fastfetch + {total - base} local); {len(names)} name entries; '
          f'{len({n.casefold() for n in names})} distinct casefolded names.')


if __name__ == "__main__":
    main()
