package node

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"tailscale.com/ipn"
)

var testStateKey = [32]byte{0x56, 0x65, 0x74, 0x72, 0x6f}

func openTestStore(t *testing.T, dir string, key [32]byte) *sealedStateStore {
	t.Helper()
	s, err := openSealedStateStore(dir, key)
	if err != nil {
		t.Fatalf("openSealedStateStore = %v", err)
	}
	return s
}

func writeTestState(t *testing.T, s *sealedStateStore, id ipn.StateKey, value []byte) {
	t.Helper()
	if err := s.WriteState(id, value); err != nil {
		t.Fatalf("WriteState(%q) = %v", id, err)
	}
}

func TestSealedStateReopensUnderItsKeyAsAnOwnerOnlyFile(t *testing.T) {
	dir := t.TempDir()
	s := openTestStore(t, dir, testStateKey)
	writeTestState(t, s, ipn.MachineKeyStateKey, []byte("privkey:0123"))
	writeTestState(t, s, "_obsolete", []byte("gone"))
	writeTestState(t, s, "_obsolete", nil)

	reopened := openTestStore(t, dir, testStateKey)
	if got, err := reopened.ReadState(ipn.MachineKeyStateKey); err != nil || string(got) != "privkey:0123" {
		t.Errorf("ReadState(machine key) = %q, %v; want %q, nil", got, err, "privkey:0123")
	}
	if got, err := reopened.ReadState("_obsolete"); !errors.Is(err, ipn.ErrStateNotExist) {
		t.Errorf("ReadState(deleted key) = %q, %v; want ErrStateNotExist", got, err)
	}
	info, err := os.Stat(filepath.Join(dir, stateFileName))
	if err != nil {
		t.Fatal(err)
	}
	if mode := info.Mode().Perm(); mode != 0o600 {
		t.Errorf("state file mode = %v; want 0600", mode)
	}
}

func TestSealedStateRefusesAWrongKeyOrADamagedFile(t *testing.T) {
	tests := []struct {
		name   string
		key    [32]byte
		damage func([]byte) []byte
	}{
		{"wrong key", [32]byte{0x01}, func(b []byte) []byte { return b }},
		{"flipped byte", testStateKey, func(b []byte) []byte { b[len(b)-1] ^= 0x01; return b }},
		{"cut after header", testStateKey, func(b []byte) []byte { return b[:len(stateFileHeader)] }},
		{"empty file", testStateKey, func([]byte) []byte { return nil }},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			dir := t.TempDir()
			writeTestState(t, openTestStore(t, dir, testStateKey), ipn.MachineKeyStateKey, []byte("privkey:0123"))
			path := filepath.Join(dir, stateFileName)
			sealed, err := os.ReadFile(path)
			if err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(path, tt.damage(sealed), 0o600); err != nil {
				t.Fatal(err)
			}

			if s, err := openSealedStateStore(dir, tt.key); !errors.Is(err, ErrStateUnreadable) {
				t.Errorf("openSealedStateStore = %v, %v; want ErrStateUnreadable", s, err)
			}
		})
	}
}

func TestSealedStateSealsEachWriteUnderANewNonce(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, stateFileName)
	s := openTestStore(t, dir, testStateKey)
	readSealed := func() []byte {
		b, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		return b
	}

	writeTestState(t, s, ipn.MachineKeyStateKey, []byte("privkey:0123"))
	first := readSealed()
	writeTestState(t, s, ipn.MachineKeyStateKey, []byte("privkey:4567"))
	writeTestState(t, s, ipn.MachineKeyStateKey, []byte("privkey:0123"))

	if second := readSealed(); bytes.Equal(first, second) {
		t.Errorf("two writes of the same state gave the same sealed bytes %x", first)
	}
}
