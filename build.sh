#!/usr/bin/env bash
# Offline build: logos are embedded Silbón data, not an external database.
set -euo pipefail
cd -- "$(dirname -- "$0")"
do_install=false
if [[ $# == 1 && $1 == --install ]]; then
    do_install=true
elif (( $# != 0 )); then
    printf 'Usage: %s [--install]\n' "$0" >&2
    exit 2
fi
compiler="${SILBONC:-${RFCLC:-silbonc}}"
if ! command -v "$compiler" >/dev/null 2>&1; then
    echo "SilFetch requires a Silbón Ascension compiler with .sl support. Set SILBONC=/path/to/silbonc." >&2
    exit 127
fi
opt="${OPT_LEVEL:-2}"
case "$opt" in 0|1|2|3);; *) echo 'OPT_LEVEL must be 0, 1, 2 or 3' >&2; exit 2;; esac
mkdir -p build
tmp="$(mktemp build/.silfetch.XXXXXX)"
install_tmp=
cleanup() {
    if [[ -n "$tmp" ]]; then rm -f -- "$tmp"; fi
    if [[ -n "$install_tmp" ]]; then rm -f -- "$install_tmp"; fi
}
trap cleanup EXIT
"$compiler" src/main.sl --libc "-O$opt" -o "$tmp"
chmod 755 "$tmp"
mv -fT -- "$tmp" build/silfetch
tmp=
printf '%s\n' "Built $PWD/build/silfetch"
if $do_install; then
    bindir="${SILFETCH_BINDIR:-$HOME/.local/bin}"
    destination="$bindir/silfetch"
    mkdir -p -- "$bindir"
    if [[ -L "$destination" || ( -e "$destination" && ! -f "$destination" ) ]]; then
        printf 'Refusing to replace non-regular install destination: %s\n' "$destination" >&2
        exit 1
    fi
    install_tmp="$(mktemp "$bindir/.silfetch.XXXXXX")"
    install -m 755 -- build/silfetch "$install_tmp"
    mv -fT -- "$install_tmp" "$destination"
    install_tmp=
    printf '%s\n' "Installed $destination"
fi
