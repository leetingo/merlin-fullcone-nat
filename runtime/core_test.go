package main

import (
	"reflect"
	"strings"
	"testing"
	"time"
)

func TestParseConfigClients(t *testing.T) {
	c, err := parseConfig(map[string]string{
		"fullcone_enable":  "1",
		"fullcone_clients": " 192.168.50.10,192.168.50.11;192.168.50.10\t10.0.0.1\r\n",
	})
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"192.168.50.10", "192.168.50.11", "10.0.0.1"}
	if !reflect.DeepEqual(c.clients, want) || !c.enabled || c.random || c.hairpin {
		t.Fatalf("got %+v", c)
	}
}

func TestParseConfigRefuses(t *testing.T) {
	for name, s := range map[string]map[string]string{
		"leading zero": {"fullcone_clients": "192.168.050.1"},
		"IPv6":         {"fullcone_clients": "fe80::1"},
		"three octets": {"fullcone_clients": "192.168.1"},
		"no clients":   {"fullcone_clients": " , "},
		"low port":     {"fullcone_scope": "all", "fullcone_random": "1", "fullcone_port_start": "80"},
		"reversed":     {"fullcone_scope": "all", "fullcone_random": "1", "fullcone_port_start": "60000", "fullcone_port_end": "40000"},
		"not a number": {"fullcone_scope": "all", "fullcone_random": "1", "fullcone_port_end": "6e4"},
	} {
		if _, err := parseConfig(s); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestParseConfigDefaults(t *testing.T) {
	c, err := parseConfig(map[string]string{"fullcone_scope": "all", "fullcone_random": "1"})
	if err != nil {
		t.Fatal(err)
	}
	if c.clients != nil || c.portStart != 40000 || c.portEnd != 60000 || !c.randomFully {
		t.Fatalf("got %+v", c)
	}
	// Ports matter only with random ports on.
	if _, err := parseConfig(map[string]string{"fullcone_scope": "all", "fullcone_port_start": "1"}); err != nil {
		t.Fatal(err)
	}
}

// The firmware sets TZ to a POSIX rule; Go alone would fall back to UTC.
func TestPOSIXTZ(t *testing.T) {
	t.Setenv("TZ", "GMT-8")
	saved := time.Local
	defer func() { time.Local = saved }()
	initLocalTime()
	if _, offset := time.Now().In(time.Local).Zone(); offset != 8*3600 {
		t.Fatalf("offset %d, want %d", offset, 8*3600)
	}
}

func TestSnapshotComparesOwnedRulesOnly(t *testing.T) {
	jump := "-A POSTROUTING -o eth0 -p udp -m comment --comment fullcone-owner -j FCN_POST"
	ours := strings.Join([]string{"-N FCN_POST", jump, "-A POSTROUTING -j MASQUERADE"}, "\n")
	foreign := strings.Join([]string{"-N FCN_POST", "-A POSTROUTING -j SNAT", jump, "-A POSTROUTING -j MASQUERADE"}, "\n")
	if snapshot(ours, "s") != snapshot(foreign, "s") {
		t.Fatal("a foreign rule ahead of the jump changes the snapshot")
	}
	if snapshot(ours, "s") == snapshot("-N FCN_POST\n-A POSTROUTING -j MASQUERADE", "s") {
		t.Fatal("a missing jump does not change the snapshot")
	}
}
