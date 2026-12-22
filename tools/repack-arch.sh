#!/bin/sh
# Relabel an .ipk for a different architecture, leaving the payload untouched.
#
# GL.iNet QSDK devices (GL-BE3600 / IPQ5332) accept only
# aarch64_cortex-a53_neon-vfpv4, while the 23.05.5 mvebu SDK emits
# aarch64_cortex-a53. The binaries are compatible; only the label differs. An
# ipk whose Architecture opkg does not accept is IGNORED rather than rejected,
# so `opkg install` reports "is up to date" and `--force-reinstall` removes the
# working package and then has nothing to install. That failure mode is why
# this exists as a script instead of a remembered sequence of commands.
#
# Usage: repack-arch.sh <in.ipk> <new-arch> [outdir]

set -e

IN=$1
NEWARCH=$2
OUTDIR=${3:-$(dirname "$IN")}

[ -n "$IN" ] && [ -n "$NEWARCH" ] || { echo "usage: $0 <in.ipk> <new-arch> [outdir]" >&2; exit 1; }
[ -f "$IN" ] || { echo "no such ipk: $IN" >&2; exit 1; }

# Resolve the input and output paths to absolute before any cd, so a relative
# path means what the caller meant and not whatever directory we end up in.
mkdir -p "$OUTDIR"
OUTDIR=$(cd "$OUTDIR" && pwd)
IN=$(cd "$(dirname "$IN")" && pwd)/$(basename "$IN")

WORK=$(mktemp -d)
# Remove only the workdir this run created.
trap 'rm -rf "$WORK"' EXIT

tar xzf "$IN" -C "$WORK"
mkdir "$WORK/ctl"
tar xzf "$WORK/control.tar.gz" -C "$WORK/ctl"

OLDARCH=$(sed -n 's/^Architecture: //p' "$WORK/ctl/control")
[ -n "$OLDARCH" ] || { echo "no Architecture line in control" >&2; exit 1; }
# Temp file plus mv: `sed -i` without a suffix is GNU-only.
sed "s/^Architecture: .*/Architecture: $NEWARCH/" "$WORK/ctl/control" > "$WORK/control.new"
mv "$WORK/control.new" "$WORK/ctl/control"

PKG=$(sed -n 's/^Package: //p' "$WORK/ctl/control")
VER=$(sed -n 's/^Version: //p' "$WORK/ctl/control")
OUT="$OUTDIR/${PKG}_${VER}_${NEWARCH}.ipk"

( cd "$WORK/ctl" && tar --owner=0 --group=0 --numeric-owner -czf ../control.tar.gz ./* )
# debian-binary first: opkg reads the members in order.
( cd "$WORK" && tar czf "$OUT" ./debian-binary ./control.tar.gz ./data.tar.gz )

echo "$OLDARCH -> $NEWARCH"
echo "$OUT"
