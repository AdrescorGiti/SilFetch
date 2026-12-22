# Built-in logo catalog

**Reference:** [Fastfetch 2.72.0 (release)](https://github.com/fastfetch-cli/fastfetch/releases/tag/2.72.0), [upstream source for this release](https://github.com/fastfetch-cli/fastfetch/tree/2.72.0/src/logo). The local reference used here was the CachyOS package `fastfetch 2.72.0-1.1`. Its complete MIT notice is reproduced in [licenses/Fastfetch-MIT.txt](../licenses/Fastfetch-MIT.txt). OS names and marks identify their respective projects; this port is not affiliated with them.

There are **544 upstream built-in records** in the reference's numbered inventory, preserving small/alternate variants. This is **not 544 distinct operating systems**. Counting every upstream name as listed gives **648 entries** (canonical names + aliases, including repetitions); **646 distinct ASCII-case-insensitive lookup names**. The Crystal row deliberately contains repeated/case-varied spellings. Fastfetch's personal/custom logos are not part of those records.

For each upstream canonical name the importer requests the **built-in** renderer, top-positioned and unpadded, in an isolated temporary home with no config. Its isolated output is the colored UTF-8 artwork exactly as printed, except for the terminal newline and extra break-module/reset footer. Records are saved in upstream order. The Silbón compiler embeds the original color sequences; optional plain output may remove them from rendered art. Explicit UTF-8 aliases retain their original spelling. Lookup ignores ASCII case; it does not attempt locale-dependent case folding. The ordinary executable does not call Fastfetch or read an external logo directory.

## Supplemental designs by RFFetch (carried forward in SilFetch)

The `labs/` directory contains optional, separately attributed terminal renditions. They are selected explicitly with `silfetch --logo NAME` and do not override OS auto-detection or extend the upstream Fastfetch inventory. The generator appends them to the 544 upstream records in filename order. Every supplemental JSON file has a `names` array (first entry canonical), `art` containing UTF-8 lines with no ending newline, and a `source` with a primary-source URL; additional provenance and rights fields are permitted. Supplemental names must be unique case-insensitively, including against the upstream records. Artwork may include color/style SGR escapes but no other terminal controls.

The separate `symbols/` directory follows all lab entries. Its Star of David is an original geometric rendering of the two outlines on the Israeli flag ([official reference](https://www.gov.il/en/pages/the-flag-and-the-emblem)). The static front view is an embedded asset; the animation in `src/star3d.sl` projects an actual 3D mesh, not a sequence of stored frames. `--list-ai-logos` excludes these symbols.

The `OpenAI` rendition follows the current standalone Blossom silhouette using the unchanged viewBox and clear space of the [official mark](https://openai.com/brand/) (black SVG in the official logo download, rasterized as a 72×72 alpha mask and sampled into 36×18 Braille cells using the terminal's foreground color). It is an optional local terminal rendition, not an official logo file and not affiliated with or endorsed by OpenAI. The source design belongs to OpenAI and is governed by its linked brand/trademark terms, not the Fastfetch MIT license. The source file itself is not included. The individual supplemental JSON files record the reference and attribution for each respective design; no ownership of their source marks or broad reuse permission is asserted.

Maintenance commands (project root, Python 3):

```sh
# Deterministic, offline regeneration from the included snapshot:
python3 tools/generate_logos.py
# Compare generated source without writing:
python3 tools/generate_logos.py --check
# Optional developer check: compare every asset against the reference executable:
python3 tools/generate_logos.py --capture /usr/bin/fastfetch --check
# Compare native ELF outputs at -O0, -O1, -O2 and -O3 against all upstream and local records:
python3 -B tools/verify_logo_elf.py --fastfetch /usr/bin/fastfetch
```

The importer intentionally refuses other upstream versions: to port newer assets explicitly review the version pin, count, release reference, parsing/format assumptions, upstream license and changed fixtures first. The generated module contains literal SGR escape bytes inside the source strings, preserving the encoding used by the original RFCL project. The JSON snapshot encodes them as printable JSON escapes.
