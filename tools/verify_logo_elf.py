#!/usr/bin/env python3
"""Compile a real Silbón ELF and compare every catalog field after native decoding."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from generate_logos import DATA, TARGET, capture, full_catalog


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--fastfetch", help="recapture all reference fields from installed Fastfetch 2.72.0")
    a = ap.parse_args()
    upstream = capture(a.fastfetch) if a.fastfetch else json.loads(DATA.read_text(encoding="utf-8"))
    catalog = full_catalog(upstream)["logos"]
    with tempfile.TemporaryDirectory(prefix="silfetch-verify-logos-") as t:
        work = Path(t)
        shutil.copyfile(TARGET, work/"logos.sl")
        (work/"main.sl").write_text(r"""mod logos;
import std;
fn main() -> i32 {
    for i in 0..logos::count() {
        std::write(logos::name(i)); std::write("\0");
        std::write(logos::aliases(i)); std::write("\0");
        std::write(logos::art(i)); std::write("\0");
    }
    return 0;
}
""")
        for opt in ("-O0", "-O1", "-O2", "-O3"):
            subprocess.run([os.environ.get("SILBONC") or os.environ.get("RFCLC") or "silbonc", "main.sl", opt, "-o", "test"], cwd=work, check=True)
            fields = subprocess.check_output([str(work/"test")], cwd=work).decode("utf-8").split("\0")
            expected = [v for e in catalog for v in (e["names"][0], "|".join(e["names"]), e["art"])] + [""]
            if fields != expected:
                first = next((i for i, (x,y) in enumerate(zip(fields, expected)) if x != y), min(len(fields),len(expected)))
                raise SystemExit(f"mismatch at record {first//3} field {first%3}")
            print(f"{opt}: {len(catalog)}/{len(catalog)} names, alias groups and artwork matched byte-for-byte "
                  f"({len(upstream['logos'])} Fastfetch records + {len(catalog) - len(upstream['logos'])} local records).")

if __name__ == "__main__":
    main()
