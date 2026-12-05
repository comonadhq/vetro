package main

import (
	"errors"
	"fmt"
	"path/filepath"
	"testing"

	"github.com/comonadhq/vetro/tailnet/node"
)

func TestEveryCallRefusesAHandleWithNoNode(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "node")
	opened, err := newNode(fmt.Sprintf(`{"hostname":"macbook-pro-vetro","dir":%q,"stateKey":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="}`, dir))
	if err != nil {
		t.Fatalf("newNode = %v", err)
	}
	if err := closeNode(opened); err != nil {
		t.Fatalf("closeNode = %v", err)
	}

	for _, handle := range []int64{0, opened} {
		calls := map[string]error{
			"start":             startNode(handle),
			"begin login":       beginLogin(handle),
			"logout":            logout(handle),
			"close":             closeNode(handle),
			"start relay":       startRelay(handle, node.HostRelayPort, 50000),
			"close relays":      closeRelays(handle),
			"close flow":        closeFlow(handle, 50000, "100.64.0.2", 41641),
			"close packet path": closePacketPath(handle, 50000),
			"status":            second(nodeStatus(handle)),
			"whois":             second(whois(handle, "100.64.0.2:41641")),
			"ping":              second(ping(handle, "nHost1")),
			"open packet path":  second(openPacketPath(handle, "nHost1")),
			"relay source":      third(relaySource(handle, 50000)),
		}
		for name, err := range calls {
			if !errors.Is(err, errUnknownHandle) {
				t.Errorf("%s with handle %d = %v; want errUnknownHandle", name, handle, err)
			}
		}
	}
}

func second[T any](_ T, err error) error { return err }

func third[T, U any](_ T, _ U, err error) error { return err }

func TestConfigNeedsA32ByteStateKey(t *testing.T) {
	tests := []struct {
		name    string
		json    string
		want    node.Config
		wantErr error
	}{
		{
			name: "full config",
			json: `{"hostname":"macbook-pro-vetro","dir":"/state","stateKey":"AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA=","controlURL":"http://127.0.0.1:9"}`,
			want: node.Config{
				Hostname:   "macbook-pro-vetro",
				Dir:        "/state",
				StateKey:   [32]byte{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32},
				ControlURL: "http://127.0.0.1:9",
			},
		},
		{
			name:    "16-byte key",
			json:    `{"hostname":"macbook-pro-vetro","dir":"/state","stateKey":"AQIDBAUGBwgJCgsMDQ4PEA=="}`,
			wantErr: node.ErrInvalidConfig,
		},
		{
			name:    "unknown field",
			json:    `{"hostname":"macbook-pro-vetro","dir":"/state","stateKey":"AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA=","authKey":"tskey-auth-x"}`,
			wantErr: node.ErrInvalidConfig,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := parseConfig(tt.json)
			if !errors.Is(err, tt.wantErr) || got != tt.want {
				t.Errorf("parseConfig = %+v, %v; want %+v, %v", got, err, tt.want, tt.wantErr)
			}
		})
	}
}

func TestErrorJSONNamesTheCodeThatSwiftMaps(t *testing.T) {
	err := fmt.Errorf("%w: nHost1", node.ErrPeerNotFound)
	want := `{"code":"peerNotFound","message":"node: no peer has this stable node ID: nHost1"}`
	if got := errorJSON(err); got != want {
		t.Errorf("errorJSON = %s; want %s", got, want)
	}
}
