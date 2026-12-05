#!/bin/sh

# End-to-end tests: the release runs unmodified on the fake router of
# tests/fixtures/router.sh, and each scenario checks what a user can see:
# the nat table, cleared flows, settings, the page and leftover files.

set -eu

BASE=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
. "$BASE/tests/fixtures/router.sh"
TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT

fail() {
	printf 'FAIL: %s\n' "$*" >&2
	exit 1
}

RELEASE=$TEST_ROOT/release
sh "$BASE/tests/fixtures/build-runtime.sh" "$RELEASE" || fail 'cannot build the runtime'

# ------------------------------------------------------------------ helpers --

ADDON=/jffs/addons/fullcone
MASQ='RULE|POSTROUTING|-o eth0 -j MASQUERADE'
OWNER='-m comment --comment fullcone-owner'

new_router() {
	R=$TEST_ROOT/$1
	make_router "$R"
	printf '%s\n' "$MASQ" > "$R/iptables.state"
	printf '%s\n' '#!/bin/sh' '/opt/other-addon start' 'exit 0' > "$R/jffs/scripts/nat-start"
	printf '%s\n' 'other_addon_key keep' > "$R/jffs/addons/custom_settings.txt"
}

on_router() {
	PATH="$R/bin:$PATH" MERLIN_ROOT="$R" FULLCONE_LOCK_WAIT_SECONDS=2 "$@"
}

install() { on_router sh "${1:-$RELEASE}/install.sh" >/dev/null; }
fc() { on_router sh "$R$ADDON/fullcone.sh" "$@"; }
hook() { on_router sh "$R/jffs/scripts/$1" >/dev/null 2>&1; }

# settings: the saved settings become stdin, beside another addon's setting.
settings() {
	{
		printf '%s\n' 'other_addon_key keep'
		cat
	} > "$R/jffs/addons/custom_settings.txt"
}

setting() { sed -n "s/^$1 //p" "$R/jffs/addons/custom_settings.txt"; }

owned_rules() { grep -e '|FCN_' -e 'fullcone-owner' "$R/iptables.state" | sort; }

# expect_rules: the owned part of the nat table equals stdin, in any order,
# and every owned jump comes before the firmware's MASQUERADE.
expect_rules() {
	sort > "$TEST_ROOT/expected"
	owned_rules | cmp -s - "$TEST_ROOT/expected" || {
		owned_rules | diff "$TEST_ROOT/expected" - >&2 || :
		fail "$1: nat table differs"
	}
	[ "$(grep '^RULE|POSTROUTING|' "$R/iptables.state" | tail -n 1)" = "$MASQ" ] ||
		fail "$1: an owned jump is not ahead of MASQUERADE"
}

no_rules() { [ -z "$(owned_rules)" ] || fail "$1: owned rules remain"; }

status_has() { grep -qF "$1" "$R/tmp/var/wwwext/fullcone/status.json" || fail "$2: status.json lacks $1"; }

log_has() { grep -qF "$1" "$R$ADDON/fullcone.log" || fail "$2: the log lacks: $1"; }

pages() { grep -ls 'fullcone-native-page' "$R"/www/user/*.asp | wc -l | tr -d ' '; }

# The rules for one client, without random ports or hairpin.
one_client_rules() {
	cat <<EOF
CHAIN|FCN_HAIRPIN
CHAIN|FCN_POST
CHAIN|FCN_PRE
RULE|POSTROUTING|-o eth0 -p udp $OWNER -j FCN_POST
RULE|PREROUTING|-i eth0 -p udp $OWNER -j FCN_PRE
RULE|FCN_POST|-s $1/32 -p udp $OWNER -j FULLCONENAT
RULE|FCN_PRE|-p udp $OWNER -j FULLCONENAT
EOF
}

# enabled_for IP: an installed router with the rules up for one client.
enabled_for() {
	new_router "$1"
	install
	printf 'fullcone_enable 1\nfullcone_scope clients\nfullcone_clients %s\n' "$2" | settings
	fc restart >/dev/null || fail "$1: restart failed"
}

# A reboot: tmpfs, the nat table and the loaded module are gone.  The
# firmware then runs services-start and nat-start.
reboot() {
	rm -rf "$R/tmp" "$R/var"
	mkdir -p "$R/tmp"
	rm -f "$R"/www/user/*.asp
	printf '%s\n' "$MASQ" > "$R/iptables.state"
}

wait_for() {
	_n=40
	until eval "$2"; do
		[ "$_n" -gt 0 ] || fail "$1"
		_n=$((_n - 1))
		sleep 0.25
	done
}

# ---------------------------------------------------------------- install --

new_router install
install || fail 'install failed'
for _h in nat-start firewall-start services-start services-stop service-event; do
	grep -q 'fullcone.sh' "$R/jffs/scripts/$_h" || fail "install: no $_h hook"
	[ -x "$R/jffs/scripts/$_h" ] || fail "install: $_h is not executable"
done
grep -q '/opt/other-addon start' "$R/jffs/scripts/nat-start" || fail 'install: other hook content lost'
sed -n 2p "$R/jffs/scripts/nat-start" | grep -qx '# >>> fullcone >>>' || fail 'install: hook not after the shebang'
cp "$R/jffs/scripts/nat-start" "$TEST_ROOT/nat-start.first"
[ "$(pages)" = 1 ] || fail 'install: not one page'
grep -q 'tabName: "FullCone NAT"' "$R/tmp/menuTree.js" || fail 'install: no menu tab'
grep -q " on $R/www/require/modules/menuTree.js " "$R/tmp/mounts" || fail 'install: menu not bound'
grep -q '^fullcone_status ' "$R/tmp/cru.list" || fail 'install: no status job'
status_has '"enabled":""' install
no_rules install
install || fail 'reinstall failed'
cmp -s "$TEST_ROOT/nat-start.first" "$R/jffs/scripts/nat-start" || fail 'reinstall: hook changed'
[ "$(pages)" = 1 ] || fail 'reinstall: not one page'
[ "$(grep -c 'FullCone NAT' "$R/tmp/menuTree.js")" = 1 ] || fail 'reinstall: duplicate menu tab'

# ------------------------------------------------------------------ rules --

enabled_for rules 192.168.50.2
one_client_rules 192.168.50.2 | expect_rules rules
grep -qx -- '-D -p udp --orig-src 192.168.50.2' "$R/tmp/conntrack.log" || fail 'rules: flows not cleared'
status_has '"running":true' rules
status_has '"active_clients":"192.168.50.2"' rules
log_has '已启动：scope=clients clients=192.168.50.2' rules

# A firewall event with the rules in place changes nothing and cuts no flow.
cp "$R/iptables.state" "$TEST_ROOT/state.before"
cp "$R/tmp/conntrack.log" "$TEST_ROOT/ct.before"
hook firewall-start || fail 'rules: firewall-start failed'
cmp -s "$TEST_ROOT/state.before" "$R/iptables.state" || fail 'rules: converged rules were rebuilt'
cmp -s "$TEST_ROOT/ct.before" "$R/tmp/conntrack.log" || fail 'rules: converged rules cut flows'

# The firmware rebuilt its nat table: the rules come back.
printf '%s\n' "$MASQ" > "$R/iptables.state"
hook nat-start || fail 'rules: nat-start failed'
one_client_rules 192.168.50.2 | expect_rules 'rules after a flush'

# Another addon inserts its rule at the top on every firewall event.  The
# rules stay as they are and no flow is cut.
on_router iptables -t nat -I PREROUTING 1 -i br0 -j REDIRECT
cp "$R/iptables.state" "$TEST_ROOT/state.before"
cp "$R/tmp/conntrack.log" "$TEST_ROOT/ct.before"
hook firewall-start || fail 'rules: firewall-start failed'
cmp -s "$TEST_ROOT/state.before" "$R/iptables.state" || fail 'rules: a foreign rule ahead caused a rebuild'
cmp -s "$TEST_ROOT/ct.before" "$R/tmp/conntrack.log" || fail 'rules: a foreign rule ahead cut flows'

# New clients: the flows of the old and the new devices are cleared.
printf 'fullcone_enable 1\nfullcone_clients 192.168.50.3, 192.168.50.4;192.168.50.3\n' | settings
: > "$R/tmp/conntrack.log"
fc restart >/dev/null
for _ip in 192.168.50.2 192.168.50.3 192.168.50.4; do
	grep -qx -- "-D -p udp --orig-src $_ip" "$R/tmp/conntrack.log" || fail "rules: flows of $_ip not cleared"
done
[ "$(grep -c '^RULE|FCN_POST|' "$R/iptables.state")" = 2 ] || fail 'rules: the duplicate client was not merged'

# All devices, random ports, hairpin.
settings <<'EOF'
fullcone_enable 1
fullcone_scope all
fullcone_random 1
fullcone_port_start 40000
fullcone_port_end 50000
fullcone_rand_method 1
fullcone_hairpin 1
EOF
fc restart >/dev/null
expect_rules 'all, random, hairpin' <<EOF
CHAIN|FCN_HAIRPIN
CHAIN|FCN_POST
CHAIN|FCN_PRE
RULE|POSTROUTING|-o eth0 -p udp $OWNER -j FCN_POST
RULE|PREROUTING|-i br0 -p udp $OWNER -j FCN_HAIRPIN
RULE|PREROUTING|-i eth0 -p udp $OWNER -j FCN_PRE
RULE|FCN_POST|-p udp $OWNER -j FULLCONENAT --to-ports 40000-50000 --random
RULE|FCN_PRE|-p udp -m multiport --dports 40000:50000 $OWNER -j FULLCONENAT
RULE|FCN_HAIRPIN|-p udp $OWNER -j FULLCONENAT
EOF
grep -qx -- '-D -p udp' "$R/tmp/conntrack.log" || fail 'all: flows not cleared'

# ------------------------------------------------------- refused settings --

for _case in 'fullcone_clients 192.168.050.2|设备 IP 无效' 'fullcone_clients |未填写设备 IP' \
	'fullcone_random 1|端口范围无效'; do
	enabled_for refused 192.168.50.2
	printf 'fullcone_enable 1\nfullcone_clients 192.168.50.2\nfullcone_port_start 100\n%s\n' "${_case%%|*}" | settings
	_rc=0
	fc restart >/dev/null || _rc=$?
	[ "$_rc" = 1 ] || fail "refused '${_case%%|*}': rc $_rc"
	no_rules "refused '${_case%%|*}'"
	status_has "${_case#*|}" "refused '${_case%%|*}'"
	rm -rf "$R"
done

new_router kernel
install
printf '%s\n' 5.10.0 > "$R/tmp/uname-r"
printf 'fullcone_enable 1\nfullcone_scope all\n' | settings
fc restart >/dev/null && fail 'kernel: an unsupported kernel started'
no_rules kernel
status_has '没有适配内核 5.10.0/aarch64' kernel
[ ! -f "$R/tmp/module.loaded" ] || fail 'kernel: the module was loaded'

new_router build-fails
install
printf 'fullcone_enable 1\nfullcone_scope all\n' | settings
: > "$R/tmp/fail-insert-FCN_PRE"
fc restart >/dev/null 2>&1 && fail 'build-fails: a failed build succeeded'
no_rules build-fails
status_has '规则创建失败' build-fails
rm "$R/tmp/fail-insert-FCN_PRE"
fc restart >/dev/null || fail 'build-fails: the retry failed'
status_has '"last_error":""' build-fails

# ------------------------------------------------------------------- stop --

enabled_for stop 192.168.50.2
: > "$R/tmp/conntrack.log"
on_router sh "$R/jffs/scripts/service-event" stop fullcone >/dev/null || fail 'stop: service-event failed'
no_rules stop
[ "$(setting fullcone_enable)" = 0 ] || fail 'stop: still enabled in the settings'
[ "$(setting other_addon_key)" = keep ] || fail 'stop: another setting was lost'
grep -qx -- '-D -p udp --orig-src 192.168.50.2' "$R/tmp/conntrack.log" || fail 'stop: flows not cleared'
grep -qx -- '-D -p udp --reply-src 192.168.50.2' "$R/tmp/conntrack.log" || fail 'stop: inbound flows not cleared'
log_has '已停止' stop
hook nat-start
no_rules 'stop, then nat-start'

# ---------------------------------------------------------------- reboots --

enabled_for clean-reboot 192.168.50.2
hook services-stop || fail 'clean-reboot: services-stop failed'
no_rules 'clean-reboot: services-stop'
[ -f "$R$ADDON/.clean-shutdown" ] || fail 'clean-reboot: no clean marker'
reboot
hook nat-start
one_client_rules 192.168.50.2 | expect_rules clean-reboot
hook services-start
[ "$(pages)" = 1 ] || fail 'clean-reboot: page not mounted'
[ ! -f "$R$ADDON/.clean-shutdown" ] || fail 'clean-reboot: marker not consumed'

# After a crash the rules wait, so the operator can stop the addon first.
enabled_for unclean-reboot 192.168.50.2
reboot
FULLCONE_RESUME_DELAY_SECONDS=2 hook nat-start
no_rules 'unclean-reboot: before the delay'
hook firewall-start
no_rules 'unclean-reboot: firewall-start before the delay'
log_has '上次关机不正常' unclean-reboot
wait_for 'unclean-reboot: the rules never resumed' '[ -n "$(owned_rules)" ]'
sleep 0.5
one_client_rules 192.168.50.2 | expect_rules unclean-reboot

enabled_for unclean-stop 192.168.50.2
reboot
FULLCONE_RESUME_DELAY_SECONDS=1 hook nat-start
fc stop >/dev/null
sleep 2.5
no_rules 'unclean-stop: resumed after the operator stopped'

# --------------------------------------------------------------------- lock --

enabled_for lock 192.168.50.2
mkdir -p "$R/var/lock"
python3 -I -c '
import fcntl, sys, time
f = open(sys.argv[1], "w")
fcntl.flock(f, fcntl.LOCK_EX)
open(sys.argv[2], "w").close()
time.sleep(30)
' "$R/var/lock/fullcone.flock" "$TEST_ROOT/held" &
_holder=$!
wait_for 'lock: the holder never took the lock' '[ -f "$TEST_ROOT/held" ]'
_rc=0
fc stop >/dev/null 2>&1 || _rc=$?
[ "$_rc" = 75 ] || fail "lock: a busy stop returned $_rc"
[ "$(setting fullcone_enable)" = 1 ] || fail 'lock: a busy stop changed the settings'
fc sample-status || fail 'lock: the sampler reported a busy lock'
kill -9 "$_holder"
wait "$_holder" 2>/dev/null || :
fc stop >/dev/null || fail 'lock: a killed holder kept the lock'

# Concurrent verbs run one at a time.
printf 'fullcone_enable 1\nfullcone_scope all\n' | settings
for _i in 1 2 3 4; do
	fc restart >/dev/null 2>&1 &
	hook firewall-start &
done
wait
[ "$(grep -c '^CHAIN|FCN_POST$' "$R/iptables.state")" = 1 ] || fail 'lock: concurrent builds collided'
[ "$(grep -c -- '-j FCN_POST$' "$R/iptables.state")" = 1 ] || fail 'lock: duplicate jumps'

# --------------------------------------------------------------- self-test --

new_router detect
install
cat > "$R$ADDON/tools/gostun" <<'EOF'
#!/bin/sh
case "$*" in
*"-interface eth0 -server stun.miwifi.com"*) echo 'NAT Type: Inconclusive' ;;
*"-interface eth0"*) echo 'NAT Type: Full Cone' ;;
*) echo 'NAT Type: Restricted Cone' ;;
esac
EOF
chmod 0755 "$R$ADDON/tools/gostun"
on_router sh "$R/jffs/scripts/service-event" start fullcone_detect >/dev/null || fail 'detect failed'
status_has '"diag_wan":"Full Cone"' detect
status_has '"diag_br0":"Restricted Cone"' detect

# -------------------------------------------------------------- upgrade --

enabled_for upgrade 192.168.50.2
cp "$R/iptables.state" "$TEST_ROOT/state.before"
cp "$R/tmp/conntrack.log" "$TEST_ROOT/ct.before"
UPGRADE=$TEST_ROOT/release-upgraded
sh "$BASE/tests/fixtures/build-runtime.sh" "$UPGRADE" upgraded-version
install "$UPGRADE" || fail 'upgrade: install failed'
[ "$(setting fullcone_enable)" = 1 ] || fail 'upgrade: settings lost'
cmp -s "$TEST_ROOT/state.before" "$R/iptables.state" || fail 'upgrade: rules rebuilt'
cmp -s "$TEST_ROOT/ct.before" "$R/tmp/conntrack.log" || fail 'upgrade: flows cut'
status_has '"version":"upgraded-version"' upgrade

# -------------------------------------------------------------- uninstall --

# A delayed resume is pending when the addon is removed: it must not bring
# anything back.
enabled_for uninstall 192.168.50.2
reboot
FULLCONE_RESUME_DELAY_SECONDS=2 hook nat-start
hook services-start
on_router sh "$R$ADDON/uninstall.sh" >/dev/null || fail 'uninstall failed'
sleep 3
no_rules uninstall
for _h in nat-start firewall-start services-start services-stop service-event; do
	! grep -q fullcone "$R/jffs/scripts/$_h" || fail "uninstall: the $_h hook remains"
done
grep -q '/opt/other-addon start' "$R/jffs/scripts/nat-start" || fail 'uninstall: other hook content lost'
! grep -q '^fullcone_' "$R/jffs/addons/custom_settings.txt" || fail 'uninstall: settings remain'
[ "$(setting other_addon_key)" = keep ] || fail 'uninstall: another setting was lost'
[ "$(pages)" = 0 ] || fail 'uninstall: the page remains'
! grep -q 'FullCone' "$R/tmp/menuTree.js" || fail 'uninstall: the menu tab remains'
! grep -qs fullcone "$R/tmp/cru.list" || fail 'uninstall: the status job remains'
for _left in "$R$ADDON" "$R/tmp/fullcone" "$R/tmp/var/wwwext/fullcone" "$R/var/lock/fullcone.flock"; do
	[ ! -e "$_left" ] || fail "uninstall: $_left remains"
done
on_router sh "$RELEASE/uninstall.sh" >/dev/null || fail 'uninstall: a second run failed'

printf '%s\n' 'core tests: PASS'
