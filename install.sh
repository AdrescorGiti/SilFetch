#!/bin/sh
set -eu

repo='AdrescorGiti/SilFetch'
version='v0.2.0'
url="https://github.com/$repo/releases/download/$version/silfetch-linux-x86_64"

case "$(uname -s):$(uname -m)" in
    Linux:x86_64|Linux:amd64) ;;
    *) printf '%s\n' 'SilFetch currently supports Linux x86-64 only (including WSL).' >&2; exit 1 ;;
esac

bindir=${SILFETCH_BINDIR:-"$HOME/.local/bin"}
mkdir -p "$bindir"
destination=$bindir/silfetch
if [ -L "$destination" ] || { [ -e "$destination" ] && [ ! -f "$destination" ]; }; then
    printf 'Refusing to replace non-regular file: %s\n' "$destination" >&2
    exit 1
fi
tmp=$(mktemp "$bindir/.silfetch.XXXXXXXX")
trap 'rm -f "$tmp"' EXIT HUP INT TERM
if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 -o "$tmp" "$url"
elif command -v wget >/dev/null 2>&1; then
    wget -O "$tmp" "$url"
else
    printf '%s\n' 'Install curl or wget and try again.' >&2
    exit 1
fi
chmod 755 "$tmp"
if ! "$tmp" --version >/dev/null; then
    printf '%s\n' 'The binary could not run. Linux x86-64 with glibc 2.34 or newer is required.' >&2
    exit 1
fi
mv -f "$tmp" "$destination"
printf 'Installed %s\n' "$destination"
case ":$PATH:" in
    *":$bindir:"*) ;;
    *) printf 'Add %s to your PATH to run silfetch.\n' "$bindir" ;;
esac
