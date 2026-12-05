package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
)

const (
	menuTab    = "FullCone NAT"
	pageMarker = "fullcone-native-page:fullcone"
)

// mountUI installs the page in a free WebUI slot, adds its menu tab and the
// status cron job, as the Merlin Addons API describes.
func (r *rt) mountUI() int {
	page, err := os.ReadFile(r.p.addon + "/web/fullcone.asp")
	if err != nil {
		r.setError("WebUI 页面缺失：" + err.Error())
		return 1
	}
	// The firmware finds a page's slot by its content, so the page of an
	// earlier release would keep its slot after an upgrade.
	slots, _ := filepath.Glob(r.p.root + "/www/user/user*.asp")
	for _, slot := range slots {
		if old, err := os.ReadFile(slot); err == nil && bytes.Contains(old, []byte(pageMarker)) && !bytes.Equal(old, page) {
			os.Remove(slot)
		}
	}
	slot, _ := query(nil, "sh", "-c", `. "$0" && am_get_webui_page "$1" && echo "$am_webui_page"`,
		r.p.root+"/usr/sbin/helper.sh", r.p.addon+"/web/fullcone.asp")
	if slot == "" || slot == "none" {
		r.setError("WebUI 页面槽位已满，页面未挂载")
		return 1
	}
	if err := os.WriteFile(r.p.root+"/www/user/"+slot, page, 0o644); err != nil {
		r.setError("WebUI 页面写入失败：" + err.Error())
		return 1
	}
	call(nil, "cru", "a", "fullcone_status", "* * * * * sh "+r.p.addon+"/fullcone.sh sample-status")
	if !r.addMenuTab(slot) {
		r.setError("WebUI 菜单更新失败（menuTree.js）")
		return 1
	}
	return 0
}

// The firmware serves menuTree.js from a read-only path.  Addons edit a
// copy in /tmp and bind-mount it over the original.  A bind mount keeps the
// inode it was made with, so every edit is followed by a fresh mount.
func (r *rt) addMenuTab(slot string) bool {
	live := r.p.root + "/www/require/modules/menuTree.js"
	menu := r.p.root + "/tmp/menuTree.js"
	data, err := os.ReadFile(menu)
	if err != nil {
		if data, err = os.ReadFile(live); err != nil {
			return false
		}
	}
	var b strings.Builder
	for _, l := range lines(string(data)) {
		if strings.Contains(l, `tabName: "`+menuTab+`"`) {
			continue
		}
		if strings.Contains(l, "Tools_OtherSettings.asp") {
			b.WriteString(`{url: "` + slot + `", tabName: "` + menuTab + `"},` + "\n")
		}
		b.WriteString(l + "\n")
	}
	if writeFile(menu, b.String()) != nil {
		return false
	}
	if out, _ := query(nil, "mount"); strings.Contains(out, " on "+live+" ") {
		call(nil, "umount", live)
	}
	return call(nil, "mount", "-o", "bind", menu, live)
}
