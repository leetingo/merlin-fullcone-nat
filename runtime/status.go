package main

import (
	"encoding/json"
	"os"
	"regexp"
	"strings"
	"time"
)

func stamp() string {
	return time.Now().Format("2006-01-02 15:04:05")
}

// log appends one line.  It never creates the addon directory, so a process
// that outlives an uninstall leaves nothing behind.  Past 128 KiB the log
// keeps its last 64 KiB.
func (r *rt) log(msg string) {
	f, err := os.OpenFile(r.p.log, os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o644)
	if err != nil {
		return
	}
	f.WriteString(stamp() + " " + msg + "\n")
	f.Close()
	if data, err := os.ReadFile(r.p.log); err == nil && len(data) > 128<<10 {
		writeFile(r.p.log, string(data[len(data)-64<<10:]))
	}
}

// status is what the page reads from status.json.
type status struct {
	Version       string `json:"version"`
	Model         string `json:"model"`
	Firmware      string `json:"firmware"`
	Enabled       string `json:"enabled"`
	Running       bool   `json:"running"`
	Module        bool   `json:"module"`
	Scope         string `json:"scope"`
	Clients       string `json:"clients"`
	ActiveScope   string `json:"active_scope"`
	ActiveClients string `json:"active_clients"`
	Acceleration  string `json:"acceleration"`
	PostPackets   int64  `json:"post_packets"`
	PrePackets    int64  `json:"pre_packets"`
	DiagWAN       string `json:"diag_wan"`
	DiagBR0       string `json:"diag_br0"`
	LastError     string `json:"last_error"`
	Sampled       string `json:"sampled"`
}

// publishStatus writes status.json and log.htm for the page.  The page only
// reads them.  A refresh through an apply would set freeze_duck and pause
// the firmware's WAN checks, so the cron job and every verb refresh them.
func (r *rt) publishStatus() {
	if os.MkdirAll(r.p.web, 0o755) != nil {
		return
	}
	s, _ := r.readSettings()
	table, _ := r.natTable()
	active := r.activeScope()
	wan, br0, _ := strings.Cut(readFile(r.p.diag), "\n")
	model := nvram("odmpid")
	if model == "" {
		model = nvram("productid")
	}
	st := status{
		Version:       version,
		Model:         model,
		Firmware:      nvram("firmver") + "/" + nvram("buildno") + "/" + nvram("extendno"),
		Enabled:       s["fullcone_enable"],
		Running:       running(table),
		Module:        moduleLoaded(),
		Scope:         s["fullcone_scope"],
		Clients:       s["fullcone_clients"],
		ActiveScope:   active.kind,
		ActiveClients: active.clients,
		Acceleration:  acceleration(),
		PostPackets:   r.packets(postChain),
		PrePackets:    r.packets(preChain),
		DiagWAN:       wan,
		DiagBR0:       strings.TrimSuffix(br0, "\n"),
		LastError:     readFile(r.p.lastError),
		Sampled:       stamp(),
	}
	data, _ := json.Marshal(st)
	writeFile(r.p.web+"/status.json", string(data)+"\n")
	writeFile(r.p.web+"/log.htm", readFile(r.p.log))
}

var fcHW = regexp.MustCompile(`HW Acceleration <([^>]*)>`)

// acceleration reads the Broadcom flow cache state.  It is "" without one.
func acceleration() string {
	out, _ := query(nil, "fc", "status")
	m := fcHW.FindStringSubmatch(out)
	if m == nil {
		return ""
	}
	switch m[1] {
	case "Enabled":
		return "硬件加速：已启用"
	case "Disabled":
		return "硬件加速：已关闭"
	}
	return "硬件加速：" + m[1]
}
