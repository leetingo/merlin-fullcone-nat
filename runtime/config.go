package main

import (
	"errors"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"unicode"
)

// config is what the saved settings ask for.
type config struct {
	enabled     bool
	clients     []string // empty means every LAN device
	random      bool
	portStart   int
	portEnd     int
	randomFully bool
	hairpin     bool
}

// The Addons API stores settings in custom_settings.txt as "name value"
// lines.  httpd rewrites the file when the page saves.
func (r *rt) readSettings() (map[string]string, error) {
	data, err := os.ReadFile(r.p.settings)
	if errors.Is(err, os.ErrNotExist) {
		return map[string]string{}, nil
	}
	if err != nil {
		return nil, err
	}
	s := map[string]string{}
	for _, l := range strings.Split(string(data), "\n") {
		if name, value, ok := strings.Cut(l, " "); ok {
			s[name] = value
		}
	}
	return s, nil
}

func (r *rt) writeSetting(name, value string) error {
	data, err := os.ReadFile(r.p.settings)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	var b strings.Builder
	for _, l := range strings.Split(strings.TrimSuffix(string(data), "\n"), "\n") {
		if l != "" && !strings.HasPrefix(l, name+" ") {
			b.WriteString(l + "\n")
		}
	}
	b.WriteString(name + " " + value + "\n")
	return writeFile(r.p.settings, b.String())
}

func parseConfig(s map[string]string) (config, error) {
	c := config{
		enabled:     s["fullcone_enable"] == "1",
		random:      s["fullcone_random"] == "1",
		randomFully: s["fullcone_random"] == "1" && s["fullcone_rand_method"] != "1",
		hairpin:     s["fullcone_hairpin"] == "1",
	}
	if s["fullcone_scope"] != "all" {
		seen := map[string]bool{}
		for _, f := range strings.FieldsFunc(s["fullcone_clients"], func(r rune) bool {
			return r == ',' || r == ';' || unicode.IsSpace(r)
		}) {
			// netip refuses leading zeros, which iptables would read as octal.
			ip, err := netip.ParseAddr(f)
			if err != nil || !ip.Is4() {
				return c, errors.New("设备 IP 无效：" + f)
			}
			if !seen[f] {
				seen[f] = true
				c.clients = append(c.clients, f)
			}
		}
		if len(c.clients) == 0 {
			return c, errors.New("未填写设备 IP")
		}
	}
	if c.random {
		c.portStart = number(s["fullcone_port_start"], 40000)
		c.portEnd = number(s["fullcone_port_end"], 60000)
		if c.portStart < 1024 || c.portEnd > 65535 || c.portStart >= c.portEnd {
			return c, errors.New("端口范围无效：需要 1024-65535 且起始小于结束")
		}
	}
	return c, nil
}

// number reads a decimal setting.  An empty setting takes the default.  An
// invalid one becomes 0, which the range check refuses.
func number(v string, def int) int {
	if v == "" {
		return def
	}
	n, err := strconv.Atoi(v)
	if err != nil {
		return 0
	}
	return n
}

// scope is what the rules cover.  kind is "all" or "clients"; clients is
// the client list.  status.json and the active file show it in this form.
type scope struct{ kind, clients string }

func (c config) scope() scope {
	if len(c.clients) == 0 {
		return scope{kind: "all"}
	}
	return scope{kind: "clients", clients: strings.Join(c.clients, " ")}
}
