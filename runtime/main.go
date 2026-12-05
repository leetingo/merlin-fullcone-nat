// Command fullcone is the FullCone NAT runtime for Asuswrt-Merlin.  Every
// verb brings the router to what the saved settings ask for, so running a
// verb again repairs an interrupted run.  The FCN_* chains and the rules
// with the fullcone-owner comment belong to the addon.  Nothing else in the
// nat table is changed.
package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"syscall"
	"time"
)

// version is set from manifest.tsv at build time.
var version = "dev"

const busyRC = 75 // EX_TEMPFAIL: another verb holds the lock

type paths struct {
	root, addon, settings, log, web, lock, clean string
	// Run state lives in tmpfs, so a reboot clears it with the kernel state.
	state, active, snapshot, booted, hold, lastError, diag string
}

func newPaths() paths {
	root := os.Getenv("MERLIN_ROOT")
	addon := root + "/jffs/addons/fullcone"
	state := root + "/tmp/fullcone/"
	return paths{
		root:      root,
		addon:     addon,
		settings:  root + "/jffs/addons/custom_settings.txt",
		log:       addon + "/fullcone.log",
		web:       root + "/tmp/var/wwwext/fullcone",
		lock:      root + "/var/lock/fullcone.flock",
		clean:     addon + "/.clean-shutdown",
		state:     state,
		active:    state + "active",
		snapshot:  state + "rules",
		booted:    state + "booted",
		hold:      state + "hold",
		lastError: state + "error",
		diag:      state + "diag",
	}
}

type rt struct {
	p       paths
	payload string // payload directory for the running kernel, or ""
}

func main() {
	initLocalTime()
	r := &rt{p: newPaths()}
	r.payload = r.findPayload()
	os.Exit(r.dispatch(os.Args[1:]))
}

const usage = "usage: fullcone.sh start|restart|stop|status|nat-start|firewall-start|boot|shutdown|mount-ui|detect|sample-status|service-event <event> <target>"

func (r *rt) dispatch(args []string) int {
	arg := func(i int) string {
		if i < len(args) {
			return args[i]
		}
		return ""
	}
	switch arg(0) {
	case "start", "restart":
		return r.locked(15, r.start)
	case "stop":
		return r.locked(15, r.stop)
	case "nat-start", "firewall-start":
		return r.locked(15, r.rcHook)
	case "boot":
		return r.locked(60, r.boot)
	case "shutdown":
		return r.locked(15, r.shutdown)
	case "resume":
		time.Sleep(time.Duration(resumeDelay()) * time.Second)
		// The hold stays until resume runs, so a busy lock is retried.
		rc := r.locked(60, r.resume)
		for rc == busyRC {
			rc = r.locked(60, r.resume)
		}
		return rc
	case "mount-ui":
		return r.locked(15, r.mountUI)
	case "detect":
		return r.detect()
	case "sample-status":
		return r.locked(0, func() int { return 0 })
	case "status":
		r.locked(0, func() int { return 0 })
		data, err := os.ReadFile(r.p.web + "/status.json")
		os.Stdout.Write(data)
		return boolRC(err == nil)
	case "service-event":
		switch arg(1) + " " + arg(2) {
		case "restart fullcone":
			return r.locked(15, r.start)
		case "stop fullcone":
			return r.locked(15, r.stop)
		case "start fullcone_detect":
			return r.detect()
		}
		return 0
	}
	fmt.Fprintln(os.Stderr, usage)
	return 2
}

// locked runs verb under the runtime lock, then publishes the status.  The
// kernel drops a flock when its holder exits, however it exits.  Without
// the addon directory, locked does nothing, before and after the wait.  This
// stops a verb that outlived an uninstall.  With wait 0, a busy lock is not
// an error.
// The status sampler uses it and leaves publishing to the lock holder.
func (r *rt) locked(wait int, verb func() int) int {
	if n, err := strconv.Atoi(os.Getenv("FULLCONE_LOCK_WAIT_SECONDS")); err == nil && n > 0 && wait > 0 {
		wait = n
	}
	if !exists(r.p.addon) {
		return 0
	}
	os.MkdirAll(filepath.Dir(r.p.lock), 0o755)
	f, err := os.OpenFile(r.p.lock, os.O_RDWR|os.O_CREATE, 0o644)
	if err != nil {
		r.log("错误：无法打开运行锁 " + r.p.lock)
		return 1
	}
	defer f.Close()
	for left := wait; syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil; left-- {
		if wait == 0 {
			return 0
		}
		if left == 0 {
			r.log("错误：未能获取运行锁（已有操作在执行）")
			fmt.Fprintln(os.Stderr, "错误：未能获取运行锁（已有操作在执行）")
			return busyRC
		}
		time.Sleep(time.Second)
	}
	if !exists(r.p.addon) {
		return 0
	}
	os.MkdirAll(r.p.state, 0o755)
	rc := verb()
	r.publishStatus()
	return rc
}

func boolRC(ok bool) int {
	if ok {
		return 0
	}
	return 1
}

func exists(path string) bool {
	_, err := os.Stat(path)
	return err == nil
}

func readFile(path string) string {
	data, _ := os.ReadFile(path)
	return string(data)
}

// writeFile replaces path through a temp file in the same directory, so a
// reader never sees a partial file.
func writeFile(path, content string) error {
	f, err := os.CreateTemp(filepath.Dir(path), "."+filepath.Base(path)+".*")
	if err != nil {
		return err
	}
	_, err = f.WriteString(content)
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(f.Name(), path)
	}
	if err != nil {
		os.Remove(f.Name())
	}
	return err
}
