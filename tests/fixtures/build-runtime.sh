#!/bin/sh

# Stages a release tree for the tests: the repository's fullcone/ plus the
# runtime binary built for this host.  The version comes from manifest.tsv
# unless $2 overrides it (a test that needs a second, different build).

set -eu

REPO=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
OUT=${1:?usage: build-runtime.sh <out-dir> [version]}
VERSION=${2:-$(sed -n 's/^version	//p' "$REPO/fullcone/manifest.tsv" | head -n 1)}
cp -R "$REPO/fullcone" "$OUT"
(cd "$REPO/runtime" && go build -trimpath -ldflags "-X main.version=$VERSION" -o "$OUT/fullcone" .)

# The fake router never loads the payload, so empty stand-ins let the tests
# run without the third-party binaries, which the repository does not hold.
manifest() { sed -n "s/^$1	//p" "$REPO/fullcone/manifest.tsv" | head -n 1; }
PAYLOAD=$OUT/payload/$(manifest platform)-$(manifest kernel)-$(manifest kernel_arch)
mkdir -p "$PAYLOAD"
for f in xt_FULLCONENAT.ko libipt_FULLCONENAT.so libip6t_FULLCONENAT.so; do
	[ -e "$PAYLOAD/$f" ] || : > "$PAYLOAD/$f"
done
