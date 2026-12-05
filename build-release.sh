#!/bin/sh

# Builds dist/merlin-fullcone-nat-<version>.tar.gz.  The test suites gate the
# build, and the third-party binaries must match manifest.tsv.  The same tree
# gives the same bytes: fixed file times, sorted members, root ownership and
# no gzip timestamp.

set -eu

BASE=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
export COPYFILE_DISABLE=1 LC_ALL=C TZ=UTC

fail() {
	printf 'build-release: %s\n' "$*" >&2
	exit 1
}

manifest() { sed -n "s/^$1	//p" "$BASE/fullcone/manifest.tsv" | head -n 1; }

check() {
	_want=$(manifest "$2")
	[ -n "$_want" ] && [ "$(sha256sum "$BASE/fullcone/$1" 2>/dev/null | awk '{print $1}')" = "$_want" ] ||
		fail "payload mismatch: $1"
}

VERSION=$(manifest version)
[ -n "$VERSION" ] || fail 'manifest.tsv does not define a version'
PAYLOAD=payload/$(manifest platform)-$(manifest kernel)-$(manifest kernel_arch)
check "$PAYLOAD/xt_FULLCONENAT.ko" module_sha256
check "$PAYLOAD/libipt_FULLCONENAT.so" libipt_sha256
check "$PAYLOAD/libip6t_FULLCONENAT.so" libip6t_sha256
check tools/gostun gostun_sha256

(cd "$BASE/runtime" && go test ./...) || fail 'prerequisite suite failed: go test'
sh "$BASE/tests/test_core.sh" || fail 'prerequisite suite failed: tests/test_core.sh'

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$BASE/fullcone" "$STAGE/fullcone"
rm -f "$STAGE/fullcone/fullcone"
(cd "$BASE/runtime" && CGO_ENABLED=0 GOOS=linux GOARCH=arm64 GOFLAGS= GOTOOLCHAIN=local \
	go build -trimpath -buildvcs=false -ldflags "-s -w -buildid= -X main.version=$VERSION" \
	-o "$STAGE/fullcone/fullcone" .)
find "$STAGE/fullcone" -exec touch -h -t 202001010000 {} +
(cd "$STAGE/fullcone" && find . ! -name . | sed 's|^\./||' | sort) > "$STAGE/members"
tar -C "$STAGE/fullcone" --uid 0 --gid 0 --uname root --gname root -cnf "$STAGE/archive.tar" -T "$STAGE/members"

DIST=$BASE/dist
ARCHIVE=$DIST/merlin-fullcone-nat-$VERSION.tar.gz
mkdir -p "$DIST"
gzip -n -c "$STAGE/archive.tar" > "$ARCHIVE"
(cd "$DIST" && sha256sum "$(basename "$ARCHIVE")" > SHA256SUMS)

printf 'release=%s\n' "$ARCHIVE"
printf 'runtime=%s\n' "$(go version)"
printf 'sha256=%s\n' "$(awk '{print $1}' "$DIST/SHA256SUMS")"
