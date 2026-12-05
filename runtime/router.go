package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
)

// Firmware commands are found on PATH, so the test fixture's shims stand in
// for them.

// query returns a command's stdout without trailing newlines.  Its stderr
// is discarded.
func query(env []string, name string, args ...string) (string, bool) {
	var out strings.Builder
	cmd := exec.Command(name, args...)
	cmd.Env = env
	cmd.Stdout = &out
	err := cmd.Run()
	return strings.TrimRight(out.String(), "\n"), err == nil
}

// call runs a command with its output passed through to the caller's.
func call(env []string, name string, args ...string) bool {
	cmd := exec.Command(name, args...)
	cmd.Env = env
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd.Run() == nil
}

func nvram(key string) string {
	v, _ := query(nil, "nvram", "get", key)
	return v
}

// wans lists the WAN interfaces the firmware reports, in unit order.
func wans() []string {
	var out []string
	for _, unit := range []string{"wan0", "wan1"} {
		for _, key := range []string{"_gw_ifname", "_pppoe_ifname", "_ifname"} {
			if iface := nvram(unit + key); iface != "" {
				if !slices.Contains(out, iface) {
					out = append(out, iface)
				}
				break
			}
		}
	}
	return out
}

// findPayload returns the payload directory for the running kernel and
// machine, payload/<platform>-<kernel release>-<machine>.  It returns ""
// when the release has none.
func (r *rt) findPayload() string {
	release, _ := query(nil, "uname", "-r")
	machine, _ := query(nil, "uname", "-m")
	dirs, _ := filepath.Glob(r.p.addon + "/payload/*-" + release + "-" + machine)
	if len(dirs) == 0 {
		return ""
	}
	return dirs[0]
}

// iptables loads the FULLCONENAT extension from the payload.
func (r *rt) iptEnv() []string {
	return append(os.Environ(), "XTABLES_LIBDIR="+r.payload+":/usr/lib/xtables")
}

func (r *rt) ipt(args ...string) bool {
	return call(r.iptEnv(), "iptables", args...)
}

func (r *rt) iptQuery(args ...string) (string, bool) {
	return query(r.iptEnv(), "iptables", args...)
}

func (r *rt) natTable() (string, bool) {
	return r.iptQuery("-t", "nat", "-S")
}

// packets sums the packet counters of a chain's rules.
func (r *rt) packets(chain string) int64 {
	out, _ := r.iptQuery("-t", "nat", "-L", chain, "-n", "-v", "-x")
	var total int64
	for i, l := range lines(out) {
		if f := strings.Fields(l); i >= 2 && len(f) > 0 {
			n, _ := strconv.ParseInt(f[0], 10, 64)
			total += n
		}
	}
	return total
}

const module = "xt_FULLCONENAT"

func moduleLoaded() bool {
	out, _ := query(nil, "lsmod")
	for _, l := range lines(out) {
		if strings.HasPrefix(l, module+" ") {
			return true
		}
	}
	return false
}

// flushFlows drops the flow-cache entries and the UDP conntrack entries of
// each scope, so existing flows pick up the new NAT rules.
func flushFlows(scopes ...scope) {
	// Without a flush, the Broadcom flow cache keeps the old mapping.
	exec.Command("fc", "flush").Run()
	for _, s := range scopes {
		switch s.kind {
		case "all":
			exec.Command("conntrack", "-D", "-p", "udp").Run()
		case "clients":
			// A flow that a remote peer opened has the client as its reply
			// source, not its original source.
			for _, ip := range strings.Fields(s.clients) {
				exec.Command("conntrack", "-D", "-p", "udp", "--orig-src", ip).Run()
				exec.Command("conntrack", "-D", "-p", "udp", "--reply-src", ip).Run()
			}
		}
	}
}
