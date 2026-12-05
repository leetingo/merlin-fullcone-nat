#!/bin/sh

# A fake Merlin router for tests/test_core.sh: PATH shims for the firmware
# commands the addon calls, under a MERLIN_ROOT directory.
#
# Shim state and fault switches, all under the router directory:
#   iptables.state     the nat table, "CHAIN|name" and "RULE|chain|spec" lines
#   tmp/conntrack.log  every conntrack call
#   tmp/cru.list       cron jobs
#   tmp/mounts         bind mounts, "src on dst type bind"
#   tmp/module.loaded  lsmod reports the module
#   tmp/fail-insmod    insmod fails
#   tmp/fail-insert-<chain>  iptables -I into that chain fails
#   tmp/uname-r        overrides the kernel release

# make_router DIR: a router without the addon.
make_router() {
	_r=$1
	mkdir -p "$_r/bin" "$_r/jffs/addons" "$_r/jffs/scripts" "$_r/tmp" "$_r/usr/sbin" \
		"$_r/www/user" "$_r/www/require/modules"
	: > "$_r/iptables.state"
	printf '%s\n' '[{url: "Tools_OtherSettings.asp", tabName: "Other Settings"}]' \
		> "$_r/www/require/modules/menuTree.js"

	cat > "$_r/usr/sbin/helper.sh" <<'EOF'
# The Addons API slot lookup: the slot already holding this page, else the
# first free one, else none.
am_get_webui_page() {
	am_webui_page=none
	for _n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
		_slot=$MERLIN_ROOT/www/user/user$_n.asp
		if [ -f "$_slot" ] && cmp -s "$1" "$_slot"; then am_webui_page=user$_n.asp; return; fi
		[ -e "$_slot" ] || [ "$am_webui_page" != none ] || am_webui_page=user$_n.asp
	done
}
EOF

	_shim() { cat > "$_r/bin/$1"; chmod 0755 "$_r/bin/$1"; }
	_shim nvram <<'EOF'
#!/bin/sh
case "$1 $2" in
"get productid") echo RT-BE88U ;;
"get firmver") echo 3.0.0.6 ;;
"get buildno") echo 102.8 ;;
"get extendno") echo 2 ;;
"get wan0_ifname") echo eth0 ;;
"get jffs2_scripts") echo 1 ;;
esac
EOF
	_shim uname <<'EOF'
#!/bin/sh
case "$1" in
-r) cat "$MERLIN_ROOT/tmp/uname-r" 2>/dev/null || echo 4.19.294 ;;
-m) echo aarch64 ;;
*) echo Linux ;;
esac
EOF
	_shim lsmod <<'EOF'
#!/bin/sh
[ ! -f "$MERLIN_ROOT/tmp/module.loaded" ] || echo 'xt_FULLCONENAT 16384 0'
EOF
	_shim insmod <<'EOF'
#!/bin/sh
[ ! -f "$MERLIN_ROOT/tmp/fail-insmod" ] && : > "$MERLIN_ROOT/tmp/module.loaded"
EOF
	_shim modprobe <<'EOF'
#!/bin/sh
EOF
	_shim fc <<'EOF'
#!/bin/sh
[ "$1" != status ] || echo 'HW Acceleration <Enabled>'
EOF
	_shim conntrack <<'EOF'
#!/bin/sh
echo "$*" >> "$MERLIN_ROOT/tmp/conntrack.log"
EOF
	_shim cru <<'EOF'
#!/bin/sh
_jobs=$MERLIN_ROOT/tmp/cru.list
touch "$_jobs"
grep -v "^$2 " "$_jobs" > "$_jobs.new"
[ "$1" != a ] || echo "$2 $3" >> "$_jobs.new"
mv "$_jobs.new" "$_jobs"
EOF
	_shim mount <<'EOF'
#!/bin/sh
_mounts=$MERLIN_ROOT/tmp/mounts
if [ $# = 0 ]; then cat "$_mounts" 2>/dev/null; exit 0; fi
grep -qF " on $4 " "$_mounts" 2>/dev/null && exit 1
echo "$3 on $4 type bind" >> "$_mounts"
EOF
	_shim umount <<'EOF'
#!/bin/sh
_mounts=$MERLIN_ROOT/tmp/mounts
grep -qF " on $1 " "$_mounts" || exit 1
grep -vF " on $1 " "$_mounts" > "$_mounts.new"; mv "$_mounts.new" "$_mounts"
EOF
	# The nat table.  Like the kernel, it refuses FULLCONENAT in a chain no
	# built-in chain jumps to, and it cannot delete a chain that is still
	# referenced or not empty.
	_shim iptables <<'EOF'
#!/bin/sh
_state=$MERLIN_ROOT/iptables.state
_op=$3 _chain=${4:-}
known() { case $_chain in POSTROUTING|PREROUTING) ;; *) grep -qx "CHAIN|$_chain" "$_state" ;; esac; }
case $_op in
-S)
	if [ -z "$_chain" ]; then
		awk -F'|' '$1=="CHAIN" {print "-N " $2} $1=="RULE" {print "-A " $2 " " $3}' "$_state"
		exit
	fi
	known || exit 1
	grep -qx "CHAIN|$_chain" "$_state" && echo "-N $_chain"
	awk -F'|' -v c="$_chain" '$1=="RULE" && $2==c {print "-A " $2 " " $3}' "$_state" ;;
-L)
	known || exit 1
	printf 'Chain %s\n pkts bytes target\n' "$_chain"
	awk -F'|' -v c="$_chain" '$1=="RULE" && $2==c {print "7 70 " $3}' "$_state" ;;
-N)
	known && exit 1
	echo "CHAIN|$_chain" >> "$_state" ;;
-I)
	known || exit 1
	[ ! -f "$MERLIN_ROOT/tmp/fail-insert-$_chain" ] || exit 1
	shift 5
	case " $* " in *" -j FULLCONENAT "*)
		grep -q "^RULE|P[A-Z]*ROUTING|.*-j $_chain\$" "$_state" || exit 1 ;;
	esac
	awk -F'|' -v c="$_chain" -v rule="RULE|$_chain|$*" '
		!done && $1=="RULE" && $2==c {print rule; done=1}
		{print}
		END {if (!done) print rule}' "$_state" > "$_state.new" && mv "$_state.new" "$_state" ;;
-D)
	shift 4
	grep -qxF "RULE|$_chain|$*" "$_state" || exit 1
	grep -vxF "RULE|$_chain|$*" "$_state" > "$_state.new"; mv "$_state.new" "$_state" ;;
-F)
	known || exit 1
	grep -v "^RULE|$_chain|" "$_state" > "$_state.new"; mv "$_state.new" "$_state" ;;
-X)
	known || exit 1
	grep -q "^RULE|$_chain|" "$_state" && exit 1
	grep -q -- "-j $_chain\$" "$_state" && exit 1
	grep -vx "CHAIN|$_chain" "$_state" > "$_state.new"; mv "$_state.new" "$_state" ;;
esac
EOF
}
