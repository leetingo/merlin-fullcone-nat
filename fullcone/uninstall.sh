#!/bin/sh

# Removes FullCone NAT: the rules, the hook blocks, the page and its menu
# tab, the fullcone_* settings and the addon directory.  Other content of
# the hook scripts, settings and menu stays.  Running it again finishes an
# interrupted run.

set -u

MERLIN_ROOT=${MERLIN_ROOT:-}
DST=$MERLIN_ROOT/jffs/addons/fullcone
SCRIPTS=$MERLIN_ROOT/jffs/scripts
SETTINGS=$MERLIN_ROOT/jffs/addons/custom_settings.txt
MENU=$MERLIN_ROOT/tmp/menuTree.js
LIVE_MENU=$MERLIN_ROOT/www/require/modules/menuTree.js

fail() {
	printf '错误：%s\n' "$*" >&2
	exit 1
}

# Remove the triggers first, so no new verb starts.
for _hook in nat-start firewall-start services-start services-stop service-event; do
	_file=$SCRIPTS/$_hook
	[ -f "$_file" ] || continue
	sed '/^# >>> fullcone >>>$/,/^# <<< fullcone <<<$/d' "$_file" > "$_file.new" &&
		mv "$_file.new" "$_file" && chmod 0755 "$_file" || fail "无法更新 $_file"
done
cru d fullcone_status 2>/dev/null

# The runtime is the only tool that removes the rules; keep it until they
# are gone.
if [ -x "$DST/fullcone" ]; then
	sh "$DST/fullcone.sh" stop >/dev/null || fail '规则未能清除；请重跑卸载'
fi

if [ -f "$SETTINGS" ]; then
	sed '/^fullcone_/d' "$SETTINGS" > "$SETTINGS.new" && mv "$SETTINGS.new" "$SETTINGS" ||
		fail '无法更新设置文件'
fi
for _page in "$MERLIN_ROOT"/www/user/user*.asp; do
	grep -qs 'fullcone-native-page:fullcone' "$_page" && rm -f "$_page"
done
if grep -qs 'tabName: "FullCone NAT"' "$MENU"; then
	grep -v 'tabName: "FullCone NAT"' "$MENU" > "$MENU.new" && mv "$MENU.new" "$MENU" ||
		fail '无法更新菜单'
	# A bind mount keeps the old inode; mount the edited copy again.
	if mount | grep -q " on $LIVE_MENU "; then
		umount "$LIVE_MENU" && mount -o bind "$MENU" "$LIVE_MENU" || fail '无法重新挂载菜单'
	fi
fi
rm -rf "$MERLIN_ROOT/tmp/var/wwwext/fullcone" "$MERLIN_ROOT/tmp/fullcone" \
	"$MERLIN_ROOT/var/lock/fullcone.flock" "$DST" || fail "无法删除 $DST"
printf 'FullCone NAT 已卸载。\n'
