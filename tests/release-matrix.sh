#!/usr/bin/env bash
# Offline release test. Art comes from pinned Fastfetch 2.72.0. No install or desktop windows.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
qa=build/qa
mkdir -p "$qa"
oracle="${FASTFETCH_ORACLE:-$(command -v fastfetch)}"
export PYTHONDONTWRITEBYTECODE=1
python3 -B tools/generate_logos.py --check
for level in 0 1 2 3; do
    OPT_LEVEL="$level" ./build.sh
    binary="$qa/silfetch-O$level"
    cp -- build/silfetch "$binary"
    python3 -B tests/acceptance.py --bin "$binary" --full --oracle "$oracle" 2>&1 | tee "$qa/acceptance-O$level.log"
    python3 -B tests/star3d.py "$binary" 2>&1 | tee "$qa/star3d-O$level.log"
    catalog=()
    if [[ $level == 3 ]]; then catalog=(--all); fi
    python3 -B tests/animated_logos.py --bin "$binary" "${catalog[@]}" 2>&1 | tee "$qa/animation-O$level.log"
    "$binary" --logo "Star of David" --pipe -s OS:Kernel > "$qa/static-O$level.txt"
    "$binary" --star-3d --pipe -s OS:Kernel | cmp - "$qa/static-O0.txt"
    cmp "$qa/static-O0.txt" "$qa/static-O$level.txt"
done
python3 -B tools/verify_logo_elf.py --fastfetch "$oracle"
# Install only in a temporary directory; neither this test nor a normal install may touch rffetch.
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/bin"
printf 'original command\n' > "$stage/bin/rffetch"
SILFETCH_BINDIR="$stage/bin" OPT_LEVEL=3 ./build.sh --install
cmp build/silfetch "$stage/bin/silfetch"
test "$("$stage/bin/silfetch" --version)" = "$(build/silfetch --version)"
test "$(cat "$stage/bin/rffetch")" = "original command"
mkdir "$stage/links"
ln -s "$stage/bin/rffetch" "$stage/links/silfetch"
if SILFETCH_BINDIR="$stage/links" OPT_LEVEL=3 ./build.sh --install >"$qa/install-no-clobber.log" 2>&1; then
    echo "Expected refusal: install target was a symlink" >&2
    exit 1
fi
grep -q 'Refusing to replace non-regular install destination:' "$qa/install-no-clobber.log"
test -L "$stage/links/silfetch"
test "$(cat "$stage/bin/rffetch")" = "original command"
echo "PASS isolated install, legacy-command preservation, symlink refusal"
