package main

// #include <stdlib.h>
import "C"

import (
	"os"
	"runtime/debug"
	"unsafe"

	"tailscale.com/envknob"
	_ "tailscale.com/tsnet"
)

const tailscaleModule = "tailscale.com"

func init() {
	prepareNodeEnvironment()
}

// The Go runtime copies the process environment once at load, so a later
// setenv from Swift never reaches tsnet. Set the node knobs here instead.
func prepareNodeEnvironment() {
	envknob.SetNoLogsNoSupport()
	for _, name := range []string{"TS_AUTHKEY", "TS_AUTH_KEY"} {
		if err := os.Unsetenv(name); err != nil {
			panic(err)
		}
	}
}

func linkedTailnetVersion() string {
	version := "unknown"
	if info, ok := debug.ReadBuildInfo(); ok {
		for _, dep := range info.Deps {
			if dep.Path == tailscaleModule {
				version = dep.Version
			}
		}
	}
	return tailscaleModule + "@" + version
}

//export VetroTailnetVersion
func VetroTailnetVersion() *C.char {
	return C.CString(linkedTailnetVersion())
}

//export VetroTailnetFreeString
func VetroTailnetFreeString(s *C.char) {
	C.free(unsafe.Pointer(s))
}

func main() {}
