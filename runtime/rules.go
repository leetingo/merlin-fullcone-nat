package main

import (
	"fmt"
	"strconv"
	"strings"
)

// The addon owns these chains and every rule with the owner comment.
const (
	postChain    = "FCN_POST"
	preChain     = "FCN_PRE"
	hairpinChain = "FCN_HAIRPIN"
	ownerTag     = "--comment fullcone-owner "
)

var (
	ownedChains = []string{postChain, preChain, hairpinChain}
	parents     = []string{"POSTROUTING", "PREROUTING"}
	comment     = []string{"-m", "comment", "--comment", "fullcone-owner"}
)

// ruleCommands lists the iptables calls that build c once the owned chains
// exist.  The parent jumps go first, because the kernel refuses a
// FULLCONENAT rule in a chain that no built-in chain reaches.  Every rule
// goes to position 1, so the jumps come before the firmware's NAT rules.
func ruleCommands(c config, wans []string) [][]string {
	var cmds [][]string
	add := func(chain string, match []string, action ...string) {
		cmd := append([]string{"-t", "nat", "-I", chain, "1"}, match...)
		cmd = append(cmd, comment...)
		cmds = append(cmds, append(cmd, action...))
	}
	udpFrom := func(src string) []string {
		if src == "" {
			return []string{"-p", "udp"}
		}
		return []string{"-s", src + "/32", "-p", "udp"}
	}
	sources := c.clients
	if len(sources) == 0 {
		sources = []string{""}
	}
	start, end := strconv.Itoa(c.portStart), strconv.Itoa(c.portEnd)
	nat := []string{"-j", "FULLCONENAT"}
	if c.random {
		method := "--random-fully"
		if !c.randomFully {
			method = "--random"
		}
		nat = append(nat, "--to-ports", start+"-"+end, method)
	}

	for _, iface := range wans {
		add("POSTROUTING", []string{"-o", iface, "-p", "udp"}, "-j", postChain)
		add("PREROUTING", []string{"-i", iface, "-p", "udp"}, "-j", preChain)
	}
	if c.hairpin {
		add("PREROUTING", []string{"-i", "br0", "-p", "udp"}, "-j", hairpinChain)
	}
	for _, src := range sources {
		add(postChain, udpFrom(src), nat...)
	}
	pre := []string{"-p", "udp"}
	if c.random {
		pre = append(pre, "-m", "multiport", "--dports", start+":"+end)
	}
	add(preChain, pre, "-j", "FULLCONENAT")
	if c.hairpin {
		for _, src := range sources {
			add(hairpinChain, udpFrom(src), "-j", "FULLCONENAT")
		}
	}
	return cmds
}

// signature names what a build was made from.  A saved snapshot only counts
// when the settings and WAN interfaces are still the same.
func signature(c config, wans []string) string {
	return fmt.Sprintf("%+v %v", c, wans)
}

func lines(text string) []string {
	text = strings.TrimRight(text, "\n")
	if text == "" {
		return nil
	}
	return strings.Split(text, "\n")
}

// owned is a line of `iptables -S` that belongs to the addon.
func owned(line string) bool {
	return strings.Contains(line, " FCN_") || strings.Contains(line, ownerTag)
}

// ownedJump is a jump from a built-in chain into an owned chain.
func ownedJump(line string) bool {
	return strings.Contains(line, ownerTag+"-j FCN_")
}

// snapshot reduces the nat table to what convergence compares: the owned
// lines only.  Other addons insert their rules at the top of the same parent
// chains on every firewall event.  A rebuild to win the top position would
// cut every UDP flow each time and gain nothing, because they insert again.
func snapshot(table, sig string) string {
	var b strings.Builder
	b.WriteString(sig + "\n")
	for _, l := range lines(table) {
		if owned(l) {
			b.WriteString(l + "\n")
		}
	}
	return b.String()
}

// running holds when POSTROUTING jumps to the owned chain and both target
// chains hold a FULLCONENAT rule.
func running(table string) bool {
	var jump, post, pre bool
	for _, l := range lines(table) {
		jump = jump || strings.HasPrefix(l, "-A POSTROUTING ") && strings.HasSuffix(l, "-j "+postChain)
		post = post || strings.HasPrefix(l, "-A "+postChain+" ") && strings.Contains(l, "-j FULLCONENAT")
		pre = pre || strings.HasPrefix(l, "-A "+preChain+" ") && strings.Contains(l, "-j FULLCONENAT")
	}
	return jump && post && pre
}

func (r *rt) applyRules(c config, wans []string) bool {
	for _, chain := range ownedChains {
		if !r.ipt("-t", "nat", "-N", chain) {
			return false
		}
	}
	for _, args := range ruleCommands(c, wans) {
		if !r.ipt(args...) {
			return false
		}
	}
	return true
}

// removeRules deletes the owned jumps and chains and nothing else.  It
// reports false when any owned object may remain.
func (r *rt) removeRules() bool {
	ok := true
	for _, parent := range parents {
		list, listed := r.iptQuery("-t", "nat", "-S", parent)
		ok = ok && listed
		for _, l := range lines(list) {
			if ownedJump(l) && !r.ipt(append([]string{"-t", "nat", "-D"}, strings.Fields(l)[1:]...)...) {
				ok = false
			}
		}
	}
	for _, chain := range ownedChains {
		if _, exists := r.iptQuery("-t", "nat", "-S", chain); exists {
			ok = r.ipt("-t", "nat", "-F", chain) && r.ipt("-t", "nat", "-X", chain) && ok
		}
	}
	return ok
}
