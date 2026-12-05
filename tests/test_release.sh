#!/bin/sh

# The release build: same tree, same bytes; a complete archive with an
# AArch64 runtime; the test gate and the payload check stop the build.
# It needs the third-party binaries in place.

set -eu

BASE=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
TEST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/fullcone-release-test.XXXXXX")
trap 'rm -rf "$TEST_TMP"' EXIT

fail() {
	printf 'release test failed: %s\n' "$*" >&2
	exit 1
}

# A copy of what the build reads.  The e2e suite is stubbed to keep it fast.
new_fixture() {
	_f=$TEST_TMP/$1
	mkdir -p "$_f/tests"
	cp -R "$BASE/fullcone" "$BASE/runtime" "$BASE/build-release.sh" "$_f/"
	printf '#!/bin/sh\nexit 0\n' > "$_f/tests/test_core.sh"
	printf '%s\n' "$_f"
}

F=$(new_fixture build)
"$F/build-release.sh" > "$TEST_TMP/build1.out" 2>&1 || { cat "$TEST_TMP/build1.out" >&2; fail 'build failed'; }
ARCHIVE=$(sed -n 's/^release=//p' "$TEST_TMP/build1.out")
cp "$ARCHIVE" "$TEST_TMP/first.tar.gz"
touch "$F/fullcone/fullcone.sh"
"$F/build-release.sh" > /dev/null 2>&1 || fail 'second build failed'
cmp -s "$TEST_TMP/first.tar.gz" "$ARCHIVE" || fail 'same tree produced different bytes'
(cd "$(dirname "$ARCHIVE")" && sha256sum -c SHA256SUMS > /dev/null) || fail 'SHA256SUMS does not match'

tar -tzf "$ARCHIVE" > "$TEST_TMP/members"
for m in fullcone fullcone.sh install.sh uninstall.sh manifest.tsv web/fullcone.asp \
	payload/bcmhnd-4.19.294-aarch64/xt_FULLCONENAT.ko tools/gostun LICENSES/gostun-Apache-2.0.txt; do
	grep -qx "$m" "$TEST_TMP/members" || fail "archive member missing: $m"
done

# ELF64 for AArch64 (e_machine 183), carrying the manifest version.
mkdir "$TEST_TMP/x"
tar -xzf "$ARCHIVE" -C "$TEST_TMP/x" fullcone
[ "$(od -An -t u1 -j 4 -N 1 "$TEST_TMP/x/fullcone" | tr -d ' ')" = 2 ] &&
	[ "$(od -An -t u1 -j 18 -N 1 "$TEST_TMP/x/fullcone" | tr -d ' ')" = 183 ] ||
	fail 'runtime is not an AArch64 ELF64 executable'
grep -q "$(sed -n 's/^version	//p' "$BASE/fullcone/manifest.tsv")" "$TEST_TMP/x/fullcone" ||
	fail 'runtime does not carry the manifest version'

F=$(new_fixture gate)
printf '#!/bin/sh\nexit 1\n' > "$F/tests/test_core.sh"
! "$F/build-release.sh" > "$TEST_TMP/gate.out" 2>&1 || fail 'build passed a failing test suite'
grep -q 'prerequisite suite failed' "$TEST_TMP/gate.out" || fail 'gate refusal lost its reason'

F=$(new_fixture drift)
printf 'x\n' >> "$F/fullcone/payload/bcmhnd-4.19.294-aarch64/xt_FULLCONENAT.ko"
! "$F/build-release.sh" > "$TEST_TMP/drift.out" 2>&1 || fail 'build accepted a changed payload'
grep -q 'payload mismatch' "$TEST_TMP/drift.out" || fail 'payload refusal lost its reason'

printf '%s\n' 'release tests: PASS'
