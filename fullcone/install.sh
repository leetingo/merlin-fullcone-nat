#!/bin/sh

# Installs or upgrades FullCone NAT in /jffs/addons/fullcone, adds the rc
# hooks and mounts the page.  Running it again repairs an interrupted run.
# An upgrade keeps the saved settings.

set -u

MERLIN_ROOT=${MERLIN_ROOT:-}
SRC=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
DST=$MERLIN_ROOT/jffs/addons/fullcone
SCRIPTS=$MERLIN_ROOT/jffs/scripts

fail() {
	printf '错误：%s\n' "$*" >&2
	exit 1
}

# Puts this addon's block in a hook script, right after the shebang line.
# Other content stays as it is.  An `exit` later in the script cannot skip
# the block.
add_hook() {
	_file=$SCRIPTS/$1
	[ -f "$_file" ] || printf '#!/bin/sh\n' > "$_file" || fail "无法创建 $_file"
	sed '/^# >>> fullcone >>>$/,/^# <<< fullcone <<<$/d' "$_file" |
		awk -v cmd="sh $DST/fullcone.sh $2" '
			function block() { print "# >>> fullcone >>>"; print cmd; print "# <<< fullcone <<<"; done = 1 }
			NR == 1 && /^#!/ { print; next }
			!done { block() }
			{ print }
			END { if (!done) block() }' > "$_file.new" &&
		mv "$_file.new" "$_file" && chmod 0755 "$_file" || fail "无法更新 $_file"
}

[ -x "$SRC/fullcone" ] || fail '请在解压后的发布目录内运行 install.sh'
if [ "$(nvram get jffs2_scripts)" != 1 ]; then
	nvram set jffs2_scripts=1 && nvram commit || fail '无法启用 JFFS 自定义脚本'
fi

mkdir -p "$DST" "$SCRIPTS" || fail "无法创建 $DST"
# Each entry is copied beside its target, then renamed over it.  A running
# binary cannot be written in place (ETXTBSY), and an interrupted copy must
# not leave the addon without its runtime.
for _entry in fullcone fullcone.sh uninstall.sh manifest.tsv web payload tools LICENSES; do
	[ -e "$SRC/$_entry" ] || continue
	rm -rf "$DST/.$_entry.new" &&
		cp -R "$SRC/$_entry" "$DST/.$_entry.new" &&
		rm -rf "$DST/$_entry" && mv "$DST/.$_entry.new" "$DST/$_entry" || fail "无法复制 $_entry"
done

add_hook nat-start nat-start
add_hook firewall-start firewall-start
add_hook services-start boot
add_hook services-stop shutdown
add_hook service-event 'service-event "$1" "$2"'

sh "$DST/fullcone.sh" mount-ui || fail 'WebUI 挂载失败'
# A refused start (settings, kernel) is shown on the page; only a busy lock
# means the settings were not applied.
sh "$DST/fullcone.sh" restart
[ "$?" != 75 ] || fail '文件已就位，但运行锁被占用，设置未生效；请重跑安装'
printf 'FullCone NAT %s 安装完成。\n' "$(sed -n 's/^version	//p' "$DST/manifest.tsv")"
