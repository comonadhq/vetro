package node

import (
	"encoding/json"
	"net/netip"
	"testing"
	"time"

	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
	"tailscale.com/types/key"
)

func TestStatusGivesTheSwiftShapeAndNeverReadsThePeerHomeRelay(t *testing.T) {
	expiry := time.Date(2027, 6, 1, 13, 0, 0, 0, time.FixedZone("CET", 3600))
	tests := []struct {
		name  string
		in    *ipnstate.Status
		pings map[tailcfg.StableNodeID]PingResult
		want  string
	}{
		{
			name: "running with peers",
			in: &ipnstate.Status{
				BackendState: "Running",
				Self: &ipnstate.PeerStatus{
					ID:           "nHost1",
					HostName:     "MacBook Pro",
					DNSName:      "macbook-pro-vetro.tail1234.ts.net.",
					UserID:       7,
					TailscaleIPs: []netip.Addr{netip.MustParseAddr("100.64.0.1"), netip.MustParseAddr("fd7a:115c:a1e0::1")},
					Relay:        "fra",
					KeyExpiry:    &expiry,
				},
				CurrentTailnet: &ipnstate.TailnetStatus{Name: "owner@example.com", MagicDNSSuffix: "tail1234.ts.net"},
				User:           map[tailcfg.UserID]tailcfg.UserProfile{7: {LoginName: "owner@example.com"}},
				Peer: map[key.NodePublic]*ipnstate.PeerStatus{
					key.NewNode().Public(): {ID: "nRelay3", HostName: "iPad", DNSName: "ipad-vetro.tail1234.ts.net.", Online: true, PeerRelay: "100.64.0.9:7777:vni:3", Relay: "nyc"},
					key.NewNode().Public(): {ID: "nPhone2", HostName: "iPhone", DNSName: "iphone-17-pro-vetro.tail1234.ts.net.", Online: true, CurAddr: "192.168.1.20:41641", Relay: "fra", Active: true},
					key.NewNode().Public(): {ID: "nIdle1", HostName: "Mac mini", DNSName: "mac-mini-vetro.tail1234.ts.net.", Relay: "fra", Active: true},
				},
			},
			pings: map[tailcfg.StableNodeID]PingResult{
				"nPhone2": {Kind: PingReply, LatencySeconds: 0.012},
				"nIdle1":  {Kind: PingTimedOut},
			},
			want: `{"backendState":"Running","signInURL":null,` +
				`"self":{"stableNodeID":"nHost1","nodeName":"macbook-pro-vetro","loginName":"owner@example.com",` +
				`"tailnetName":"owner@example.com","magicDNSSuffix":"tail1234.ts.net",` +
				`"addresses":["100.64.0.1","fd7a:115c:a1e0::1"],"keyExpiry":"2027-06-01T12:00:00Z"},` +
				`"homeRelayRegion":"fra","peers":[` +
				`{"stableNodeID":"nIdle1","hostName":"Mac mini","dnsName":"mac-mini-vetro.tail1234.ts.net.","online":false,` +
				`"currentAddress":null,"peerRelayAddress":null,"active":true,"lastPing":{"kind":"timedOut"}},` +
				`{"stableNodeID":"nPhone2","hostName":"iPhone","dnsName":"iphone-17-pro-vetro.tail1234.ts.net.","online":true,` +
				`"currentAddress":"192.168.1.20:41641","peerRelayAddress":null,"active":true,"lastPing":{"kind":"reply","latencySeconds":0.012}},` +
				`{"stableNodeID":"nRelay3","hostName":"iPad","dnsName":"ipad-vetro.tail1234.ts.net.","online":true,` +
				`"currentAddress":null,"peerRelayAddress":"100.64.0.9:7777:vni:3","active":false,"lastPing":null}]}`,
		},
		{
			name: "running before MagicDNS and with no key expiry",
			in: &ipnstate.Status{
				BackendState: "Running",
				Self:         &ipnstate.PeerStatus{ID: "nHost1", HostName: "macbook-pro-vetro", UserID: 7},
			},
			want: `{"backendState":"Running","signInURL":null,` +
				`"self":{"stableNodeID":"nHost1","nodeName":"macbook-pro-vetro","loginName":"","tailnetName":"","magicDNSSuffix":"",` +
				`"addresses":[],"keyExpiry":null},"homeRelayRegion":null,"peers":[]}`,
		},
		{
			name: "waiting for sign-in",
			in: &ipnstate.Status{
				BackendState: "NeedsLogin",
				AuthURL:      "https://login.tailscale.com/a/0123abcd",
				Self:         &ipnstate.PeerStatus{HostName: "macbook-pro-vetro"},
			},
			want: `{"backendState":"NeedsLogin","signInURL":"https://login.tailscale.com/a/0123abcd",` +
				`"self":null,"homeRelayRegion":null,"peers":[]}`,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := json.Marshal(statusFromIPN(tt.in, tt.pings))
			if err != nil {
				t.Fatal(err)
			}
			if string(got) != tt.want {
				t.Errorf("status JSON\n got %s\nwant %s", got, tt.want)
			}
		})
	}
}
