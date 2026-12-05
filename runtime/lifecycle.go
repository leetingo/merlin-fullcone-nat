package main

import (
	"errors"
	"os"
	"os/exec"
	"strconv"
	"strings"
)

// converge brings the rules to the saved settings.  Rules that already
// match stay as they are.  A rebuild would cut live flows, and the firmware
// runs nat-start and firewall-start often.
func (r *rt) converge() int {
	os.Remove(r.p.lastError)
	s, err := r.readSettings()
	if err != nil {
		r.setError("无法读取设置：" + err.Error())
		return 1
	}
	c, err := parseConfig(s)
	if !c.enabled {
		return r.down()
	}
	if err == nil {
		err = r.ready()
	}
	wanList := wans()
	if err == nil && len(wanList) == 0 {
		err = errors.New("未发现 WAN 接口")
	}
	if err != nil {
		r.down()
		r.setError(err.Error())
		return 1
	}

	sig := signature(c, wanList)
	if table, ok := r.natTable(); ok && readFile(r.p.snapshot) == snapshot(table, sig) {
		return 0
	}
	old := r.activeScope()
	now := c.scope()
	os.Remove(r.p.snapshot)
	r.removeRules()
	if !r.applyRules(c, wanList) {
		r.removeRules()
		flushFlows(old, now)
		os.Remove(r.p.active)
		r.setError("规则创建失败")
		return 1
	}
	if old == now {
		flushFlows(now)
	} else {
		flushFlows(old, now)
	}
	writeFile(r.p.active, now.kind+"\n"+now.clients+"\n")
	if table, ok := r.natTable(); ok {
		writeFile(r.p.snapshot, snapshot(table, sig))
	}
	r.log("已启动：scope=" + now.kind + " clients=" + now.clients)
	return 0
}

// ready loads what the rules need.  These are the payload for this kernel,
// the module and the comment match.  The firmware ships xt_comment unloaded.
func (r *rt) ready() error {
	if r.payload == "" {
		release, _ := query(nil, "uname", "-r")
		machine, _ := query(nil, "uname", "-m")
		return errors.New("发布包没有适配内核 " + release + "/" + machine + " 的模块")
	}
	if !moduleLoaded() && !call(nil, "insmod", r.payload+"/"+module+".ko") {
		return errors.New("内核模块装载失败")
	}
	exec.Command("modprobe", "xt_comment").Run()
	return nil
}

// down removes the rules and clears the flows they translated.
func (r *rt) down() int {
	os.Remove(r.p.snapshot)
	if !r.removeRules() {
		r.setError("规则清理失败")
		return 1
	}
	if exists(r.p.active) {
		flushFlows(r.activeScope())
		os.Remove(r.p.active)
		r.log("已停止")
	}
	return 0
}

func (r *rt) activeScope() scope {
	kind, clients, _ := strings.Cut(readFile(r.p.active), "\n")
	return scope{kind: kind, clients: strings.TrimSuffix(clients, "\n")}
}

func (r *rt) setError(msg string) {
	writeFile(r.p.lastError, msg)
	r.log("错误：" + msg)
}

// ---------------------------------------------------------------- verbs --

// start is the operator's start, restart and the page's apply.  The
// operator is present, so start also cancels a pending delayed resume.
func (r *rt) start() int {
	r.checkBoot(false)
	os.Remove(r.p.hold)
	return r.converge()
}

// stop disables the addon.  It saves the setting first, so no later hook
// brings the rules back.
func (r *rt) stop() int {
	r.checkBoot(false)
	os.Remove(r.p.hold)
	if err := r.writeSetting("fullcone_enable", "0"); err != nil {
		r.down()
		r.setError("无法保存停用设置：" + err.Error())
		return 1
	}
	return r.down()
}

// rcHook is nat-start and firewall-start.  The firmware has rebuilt its
// firewall, which may have flushed the rules.
func (r *rt) rcHook() int {
	r.checkBoot(true)
	if exists(r.p.hold) {
		return 0
	}
	return r.converge()
}

// boot is services-start.  The rc hooks start the rules; boot mounts the
// page.
func (r *rt) boot() int {
	r.checkBoot(true)
	return r.mountUI()
}

// shutdown is services-stop.  The clean marker tells the next boot that
// this one ended in order.
func (r *rt) shutdown() int {
	if r.down() != 0 {
		return 1
	}
	return boolRC(os.WriteFile(r.p.clean, nil, 0o644) == nil)
}

// --------------------------------------------------------- unclean boots --

// checkBoot runs once per boot, in the first verb of the boot.  The
// previous boot can end without services-stop, by power loss or by a kernel
// crash that the module may have caused.  Then the rules wait resumeDelay
// seconds.  In that time the operator can disable the addon from the page
// or over SSH, before the module loads again.  Operator verbs pass hold
// false and do not wait.
func (r *rt) checkBoot(hold bool) {
	if exists(r.p.booted) {
		return
	}
	os.WriteFile(r.p.booted, nil, 0o644)
	clean := exists(r.p.clean)
	os.Remove(r.p.clean)
	if !hold || clean {
		return
	}
	if s, _ := r.readSettings(); s["fullcone_enable"] != "1" {
		return
	}
	os.WriteFile(r.p.hold, nil, 0o644)
	r.log("警告：上次关机不正常；" + strconv.Itoa(resumeDelay()) + " 秒后恢复规则，期间可在页面停用。")
	if self, err := os.Executable(); err != nil || exec.Command(self, "resume").Start() != nil {
		r.log("错误：无法启动延迟恢复；请手动运行 fullcone.sh start")
	}
}

// resume ends the wait.  An operator start or stop during the wait has
// already settled the rules, and converging again changes nothing.
func (r *rt) resume() int {
	if os.Remove(r.p.hold) == nil {
		r.log("延迟结束，按已保存设置恢复。")
	}
	return r.converge()
}

// Tests shorten the delay through the environment.
func resumeDelay() int {
	if n, err := strconv.Atoi(os.Getenv("FULLCONE_RESUME_DELAY_SECONDS")); err == nil && n >= 0 {
		return n
	}
	return 120
}
