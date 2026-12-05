package main

import (
	"encoding/binary"
	"os"
	"strings"
	"time"
)

// The firmware exports TZ as a POSIX rule such as "GMT-8" (/etc/TZ), which
// BusyBox date honors.  Go's time package looks TZ up as a zone name only and
// falls back to UTC, which would put every log line and status sample hours
// off the router's clock.  Go does parse the POSIX rule syntax in the footer
// of a TZif file, so a TZif holding only that footer makes Local follow TZ.
func initLocalTime() {
	tz := os.Getenv("TZ")
	if tz == "" || strings.HasPrefix(tz, ":") || strings.HasPrefix(tz, "/") {
		return
	}
	if _, err := time.LoadLocation(tz); err == nil {
		return
	}
	if loc, err := time.LoadLocationFromTZData("Local", posixTZif(tz)); err == nil {
		time.Local = loc
	}
}

// posixTZif is a version 2 TZif with no transitions, one UTC type, and rule
// as its footer.  Version 2 data comes twice (32-bit, then 64-bit section);
// with no transitions both sections are identical.
func posixTZif(rule string) []byte {
	section := []byte("TZif2")
	section = append(section, make([]byte, 15)...)
	// isutcnt, isstdcnt, leapcnt, timecnt, typecnt, charcnt
	for _, n := range []uint32{0, 0, 0, 0, 1, 4} {
		section = binary.BigEndian.AppendUint32(section, n)
	}
	// One type: offset 0, not DST, abbreviation at index 0.
	section = append(section, 0, 0, 0, 0, 0, 0)
	section = append(section, "UTC\x00"...)
	data := append(append([]byte{}, section...), section...)
	return append(data, "\n"+rule+"\n"...)
}
