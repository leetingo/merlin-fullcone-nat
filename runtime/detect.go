package main

import (
	"os/exec"
	"strings"
)

// The self-test tries these STUN servers in order.  Some ISPs cannot reach
// one of them.
var stunServers = []string{"stun.miwifi.com:3478", "stun.qq.com:3478", "stun.voipgate.com:3478"}

// detect is the page's self-test.  It finds the NAT type the router itself
// gets on the WAN and on br0.  The probe takes tens of seconds, so it runs
// outside the lock.  Only the result is written under the lock.
func (r *rt) detect() int {
	wan, br0 := "检测失败", ""
	if list := wans(); len(list) > 0 {
		if t := r.natType(list[0]); t != "" {
			wan, br0 = t, r.natType("br0")
		}
	}
	return r.locked(15, func() int {
		writeFile(r.p.diag, wan+"\n"+br0+"\n")
		r.log("自检：WAN " + wan + " / br0 " + br0)
		return boolRC(wan != "检测失败")
	})
}

// natType asks the servers in order and stops at the first conclusive
// answer.  It returns the last answer, or "" when no server answered.
func (r *rt) natType(iface string) string {
	answer := ""
	for _, server := range stunServers {
		out, _ := exec.Command(r.p.addon+"/tools/gostun", "-interface", iface, "-server", server,
			"-type", "ipv4", "-timeout", "5", "-verbose", "0").CombinedOutput()
		for _, l := range lines(string(out)) {
			if t, ok := strings.CutPrefix(l, "NAT Type: "); ok {
				answer = t
			}
		}
		if answer != "" && !strings.HasPrefix(answer, "Inconclusive") {
			break
		}
	}
	return answer
}
