#!/usr/bin/env bash
# publish-feed-ci.sh -- CI-friendly wrapper that stages downloaded build
# artifacts into build/feed-input/ and produces a signed feed under
# build/feed/ ready to be deployed to gh-pages by an outer step.
#
# This script accepts the GitHub-specific signing-key value via env var so
# the same script runs locally. It does NOT push to git; the caller (the
# workflow) handles that with a stock action.
#
# Inputs (env vars):
#   USIGN_SECRET_KEY     -- the usign secret key file, base64-encoded (it is
#                           decoded with base64 -d below). Required. The landing page states unconditionally
#                           that the feed is signed, and its install steps make
#                           the reader check the key fingerprint before trusting
#                           anything. A run without the key would publish a page
#                           that lies, and every reader's install would fail at
#                           the signature check instead. Missing key is a
#                           publication error, not a warning.
#   BASE_URL             -- public URL the feed will be served from (recorded
#                           in feed-info.json). Optional but recommended.
#   REPACK_TO_ARCH       -- pass-through to publish-feed.sh. Default repacks
#                           aarch64_cortex-a53 -> aarch64_cortex-a53_neon-vfpv4
#                           so QSDK / GL.iNet devices can install without a
#                           local repack step.
#   ARTIFACT_ROOT        -- directory containing per-target subdirs of .ipk
#                           files plus a luci/ subdir for the _all luci ipk.
#                           Defaults to build/artifacts.
#
# Layout expected under ARTIFACT_ROOT (matches what the workflow downloads):
#   <ARTIFACT_ROOT>/aarch64_cortex-a53/*.ipk
#   <ARTIFACT_ROOT>/x86_64/*.ipk
#   <ARTIFACT_ROOT>/luci/*.ipk
#
# Outputs:
#   build/feed-input/<target>/*.ipk         (staged copies)
#   build/feed/<target>/{Packages,Packages.gz,Packages.sig,*.ipk}
#   build/feed/feed-info.json
#   build/feed/pub.key                      (always; see PUB_KEY_FILE)
#   build/feed/index.html                   (landing page)
#   build/feed/fonts/*                      (self-hosted fonts for the page)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

ARTIFACT_ROOT="${ARTIFACT_ROOT:-$REPO_ROOT/build/artifacts}"
FEED_INPUT="$REPO_ROOT/build/feed-input"
FEED_OUT="$REPO_ROOT/build/feed"
# NOT build/keys/: docs/feed-publishing-setup.md tells the maintainer to keep
# their real keypair there, and this file is shredded below. A maintainer
# reproducing the CI run locally would destroy their own signing key.
KEYS_DIR=""
SECRET_KEY_FILE=""
cleanup_secret() { [ -n "$KEYS_DIR" ] && rm -rf "$KEYS_DIR"; return 0; }
trap cleanup_secret EXIT
PUB_KEY_FILE="${PUB_KEY_FILE:-$REPO_ROOT/docs/pub.key}"
BASE_URL="${BASE_URL:-}"
# Default repack pair: vanilla aarch64_cortex-a53 -> QSDK arch tag. Users
# can override or disable by passing REPACK_TO_ARCH= (empty) explicitly.
REPACK_TO_ARCH="${REPACK_TO_ARCH-aarch64_cortex-a53:aarch64_cortex-a53_neon-vfpv4}"

echo "==> ARTIFACT_ROOT: $ARTIFACT_ROOT"
echo "==> FEED_INPUT:    $FEED_INPUT"
echo "==> FEED_OUT:      $FEED_OUT"
echo "==> BASE_URL:      ${BASE_URL:-<unset>}"
echo "==> REPACK_TO_ARCH: ${REPACK_TO_ARCH:-<none>}"

# Stage artifacts into build/feed-input/<target>/.
rm -rf "$FEED_INPUT"
mkdir -p "$FEED_INPUT"

stage_target() {
    local target="$1"
    local src="$ARTIFACT_ROOT/$target"
    if [ ! -d "$src" ]; then
        echo "WARN: no artifact dir $src; skipping $target" >&2
        return 0
    fi
    mkdir -p "$FEED_INPUT/$target"
    # Only the openziti packages -- the SDK build tree dumps ~200 unrelated
    # ipks (linux-firmware, kmods, ...) we do not want to publish.
    for pat in 'ziti-edge-tunnel_*.ipk' 'llhttp9_*.ipk' 'ziti-router_*.ipk'; do
        for f in "$src"/$pat; do
            [ -f "$f" ] || continue
            cp -f "$f" "$FEED_INPUT/$target/"
        done
    done
}

# Detect targets present under ARTIFACT_ROOT (everything except luci/).
shopt -s nullglob
for tdir in "$ARTIFACT_ROOT"/*/; do
    name=$(basename "$tdir")
    [ "$name" = "luci" ] && continue
    stage_target "$name"
done

# luci-app-ziti is Architecture: all -- copy into every per-target dir.
if [ -d "$ARTIFACT_ROOT/luci" ]; then
    for tdir in "$FEED_INPUT"/*/; do
        for f in "$ARTIFACT_ROOT/luci"/luci-app-ziti_*.ipk; do
            [ -f "$f" ] || continue
            cp -f "$f" "$tdir"
        done
    done
fi

echo "==> Staged feed-input contents:"
shopt -s globstar
staged=( "$FEED_INPUT"/**/*.ipk )
if [ ${#staged[@]} -gt 0 ]; then
    printf '  %s\n' "${staged[@]}" | sort
fi

# Materialize the signing key from the env var. The key file
# never lands in an artifact; it lives only in this job's workspace and is
# wiped on shutdown.
if [ -z "${USIGN_SECRET_KEY:-}" ]; then
    echo "ERROR: USIGN_SECRET_KEY is not set, so this run would publish an" >&2
    echo "       UNSIGNED feed under a page that advertises a signed one and" >&2
    echo "       tells readers to verify the key. Refusing to publish." >&2
    echo "       For an unsigned feed to test with locally, run" >&2
    echo "       tools/publish-feed.sh directly." >&2
    exit 1
fi
KEYS_DIR=$(mktemp -d)
chmod 700 "$KEYS_DIR"
SECRET_KEY_FILE="$KEYS_DIR/sec.key"
( umask 077; printf '%s' "$USIGN_SECRET_KEY" | base64 -d > "$SECRET_KEY_FILE" )
sign_arg=(-v "$SECRET_KEY_FILE:/keys/sec.key:ro" -e "SIGN_KEY=/keys/sec.key")

# Build the publish-feed image (cheap if cached).
docker build -t openwrt-openziti-feed -f "$SCRIPT_DIR/Dockerfile.feed" "$SCRIPT_DIR"

# Build into a directory this script creates and owns, never into the old build/feed: anything left there by an
# earlier run (say an ARM index from a run that also published ARM) would otherwise be scanned and advertised.
# The finished, verified tree replaces build/feed at the very end.
mkdir -p "$REPO_ROOT/build"
FEED_NEW=$(mktemp -d "$REPO_ROOT/build/feed.new.XXXXXX")
chmod 755 "$FEED_NEW"
# Any failure below aborts the run under set -e, so clear the half-built tree rather than leaving one per attempt.
# The final mv clears FEED_NEW first, so a successful run has nothing to remove.
trap 'if [ -n "${FEED_NEW:-}" ] && [ -d "$FEED_NEW" ]; then rm -rf "$FEED_NEW"; fi' EXIT
echo "==> Building into fresh $FEED_NEW"

# Run the feed builder. publish-feed.sh handles repacking when REPACK_TO_ARCH
# is set. It also writes feed-info.json at the root.
docker run --rm \
    -v "$FEED_INPUT:/ipks:ro" \
    -v "$FEED_NEW:/out" \
    "${sign_arg[@]}" \
    -e IPK_ROOT=/ipks \
    -e OUT_DIR=/out \
    -e BASE_URL="$BASE_URL" \
    -e REPACK_TO_ARCH="$REPACK_TO_ARCH" \
    openwrt-openziti-feed

# Wipe the secret key as soon as it is no longer needed, so a misconfigured
# artifact upload step cannot leak it. The EXIT trap covers the paths that leave
# before this point, including a docker failure.
if [ -n "$SECRET_KEY_FILE" ] && [ -f "$SECRET_KEY_FILE" ]; then
    shred -u "$SECRET_KEY_FILE" 2>/dev/null || rm -f "$SECRET_KEY_FILE"
fi

# Copy the public key to the feed root so end users can curl it directly. Step
# one of the published install is to fetch this file, so a feed without it is
# not installable.
if [ ! -f "$PUB_KEY_FILE" ]; then
    echo "ERROR: $PUB_KEY_FILE not found. The published install starts by" >&2
    echo "       fetching pub.key from the feed root. Refusing to publish." >&2
    exit 1
fi
cp -f "$PUB_KEY_FILE" "$FEED_NEW/pub.key"
echo "==> Published pub.key at feed root"

# Fingerprint of the signing key, rendered into the landing page so a reader
# can compare it against the pub.key they just downloaded. A usign public key
# is base64 of a 2-byte algorithm id, an 8-byte key id, then the key itself;
# usign -F prints that key id as hex, and so does this. Deriving it here keeps
# the script free of a usign binary outside the container. The page tells the
# reader to install nothing unless this matches, so a placeholder would break
# every install rather than degrade.
KEY_FPR=$(sed -n '2p' "$PUB_KEY_FILE" | base64 -d | od -An -v -tx1 | tr -d ' \n' | cut -c5-20)
if [ ${#KEY_FPR} -ne 16 ]; then
    echo "ERROR: derived a malformed fingerprint ('$KEY_FPR') from $PUB_KEY_FILE;" >&2
    echo "       expected 16 hex characters. Refusing to publish." >&2
    exit 1
fi
echo "==> Signing key fingerprint: $KEY_FPR"

# Prove the published pub.key is the mate of the key that just signed the feed.
# Nothing else checks this: rotating USIGN_SECRET_KEY without updating
# docs/pub.key yields a feed whose indexes are signed, whose advertised
# fingerprint matches the key readers download, and which fails verification on
# every device. Verifying a real signature is the only way to catch it, and the
# feed container already carries usign.
echo "==> Verifying every Packages.sig against the published pub.key"
docker run --rm --entrypoint /bin/sh \
    -v "$FEED_NEW:/out:ro" \
    openwrt-openziti-feed -c '
        n=0
        for idx in /out/*/Packages; do
            [ -f "$idx" ] || continue
            d=$(dirname "$idx")
            sig="$d/Packages.sig"
            if [ ! -f "$sig" ]; then
                echo "ERROR: $idx has no Packages.sig; that target is unsigned." >&2
                exit 1
            fi
            if usign -V -q -p /out/pub.key -x "$sig" -m "$idx"; then
                echo "    ok: $sig"
                n=$((n+1))
            else
                echo "ERROR: $sig does not verify against the published pub.key." >&2
                echo "       The signing key and docs/pub.key are not a pair." >&2
                exit 1
            fi
        done
        if [ "$n" = 0 ]; then
            echo "ERROR: no Packages index found; the feed is empty." >&2
            exit 1
        fi
        echo "    verified $n signed target(s)"
    '

# Static assets the landing page references (the three self-hosted fonts).
if [ -d "$SCRIPT_DIR/feed-assets" ]; then
    cp -a "$SCRIPT_DIR/feed-assets/." "$FEED_NEW/"
    echo "==> Published feed assets"
fi

# Render the landing page with BASE_URL and the key fingerprint substituted in.
INDEX_TEMPLATE="$SCRIPT_DIR/feed-index.html.template"
if [ -f "$INDEX_TEMPLATE" ]; then
    # Offer only the architectures this run produced an index for, so the page
    # never shows an install line for an ipk that is not there.
    found=""
    for idx in "$FEED_NEW"/*/Packages; do
        [ -f "$idx" ] || continue
        found="$found $(basename "$(dirname "$idx")")"
    done
    echo "==> Architectures on the landing page:${found:- <none>}"
    [ -n "$found" ] || { echo "ERROR: no architecture was published." >&2; exit 1; }
    sed -e "s|@@BASE_URL@@|${BASE_URL%/}|g" \
        -e "s|@@KEY_FPR@@|$KEY_FPR|g" \
        "$INDEX_TEMPLATE" |
    awk -v found="$found" '
        BEGIN { n = split(found, f, " "); for (i = 1; i <= n; i++) have[f[i]] = 1 }
        # Buffer the page: the first radio that survives decides the defaults.
        { line[NR] = $0 }
        END {
            # Walk the page; each radio label is a five-line block.
            first = ""; fdev = ""; fnor = 0; kept = 0
            for (i = 1; i <= NR; i++) {
                if (line[i] ~ /<input type="radio" name="arch"/) {
                    match(line[i], /value="[^"]*"/); v = substr(line[i], RSTART + 7, RLENGTH - 8)
                    if (v in have) {
                        kept++
                        if (first == "") {
                            first = v
                            match(line[i], /data-devices="[^"]*"/); fdev = substr(line[i], RSTART + 14, RLENGTH - 15)
                            fnor = (line[i] ~ /data-norouter="1"/)
                        }
                    }
                }
            }
            i = 1
            while (i <= NR) {
                s = line[i]
                if (s ~ /^    <label>$/) {
                    v = line[i + 1]; match(v, /value="[^"]*"/); v = substr(v, RSTART + 7, RLENGTH - 8)
                    if (!(v in have)) { i += 4; continue }
                    if (i + 1 <= NR) { sub(/ checked>/, ">", line[i + 1]); if (v == first) sub(/>$/, " checked>", line[i + 1]) }
                } else if (s ~ /<span id="devices">/) {
                    s = "  <p class=\"devices\"><span id=\"devices\">" fdev "</span> &middot;"
                } else if (s ~ /<a id="archlink"/) {
                    sub(/href="[^"]*"/, "href=\"" first "/\"", s)
                } else if (s ~ /<span id="archslug">/) {
                    sub(/<span id="archslug">[^<]*</, "<span id=\"archslug\">" first "<", s)
                } else if (s ~ /id="warn"/) {
                    sub(/id="warn"( hidden)?/, "id=\"warn\"" (fnor ? "" : " hidden"), s)
                } else if (s ~ /id="routernote"/) {
                    sub(/id="routernote"( hidden)?/, "id=\"routernote\"" (fnor ? " hidden" : ""), s)
                } else if (s ~ /<span id="routerpkg">/) {
                    sub(/<span id="routerpkg">[^<]*</, "<span id=\"routerpkg\">" (fnor ? "" : " ziti-router") "<", s)
                } else if (s ~ /Five architectures/) {
                    s = "    <span><b>" kept "</b> architecture" (kept == 1 ? "" : "s") " in this feed</span>"
                }
                print s
                i++
            }
        }' > "$FEED_NEW/index.html"
    echo "==> Published index.html"
fi

# Everything is built and verified: put the new tree in place. Move the old one aside rather than deleting it in
# place (the container wrote its files as root, so a delete can fail on a runner); a leftover is harmless.
if [ -e "$FEED_OUT" ]; then
    OLD="$FEED_OUT.old.$$"
    mv "$FEED_OUT" "$OLD"
    rm -rf "$OLD" 2>/dev/null || echo "WARN: could not remove $OLD; delete it by hand" >&2
fi
mv "$FEED_NEW" "$FEED_OUT"
echo "==> Feed produced at $FEED_OUT"
ls -la "$FEED_OUT"
