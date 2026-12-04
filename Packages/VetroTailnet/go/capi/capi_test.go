package main

import (
	"os"
	"testing"

	"tailscale.com/envknob"
)

func TestNodeEnvironmentTurnsOffLogUploadAndDropsAuthKeys(t *testing.T) {
	t.Setenv("TS_NO_LOGS_NO_SUPPORT", "")
	t.Setenv("TS_AUTHKEY", "tskey-auth-from-environment")
	t.Setenv("TS_AUTH_KEY", "tskey-auth-from-environment")

	prepareNodeEnvironment()

	if !envknob.NoLogsNoSupport() {
		t.Error("envknob.NoLogsNoSupport() = false; want true")
	}
	for _, name := range []string{"TS_AUTHKEY", "TS_AUTH_KEY"} {
		if value, set := os.LookupEnv(name); set {
			t.Errorf("%s = %q after prepareNodeEnvironment; want it unset", name, value)
		}
	}
}
