package node

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"testing"

	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
	"tailscale.com/types/key"
)

func statusWithPeer(id tailcfg.StableNodeID, addrs ...netip.Addr) *ipnstate.Status {
	return &ipnstate.Status{
		BackendState: "Running",
		Peer: map[key.NodePublic]*ipnstate.PeerStatus{
			key.NewNode().Public(): {ID: "nOther", TailscaleIPs: []netip.Addr{netip.MustParseAddr("100.64.0.50")}},
			key.NewNode().Public(): {ID: id, TailscaleIPs: addrs},
		},
	}
}

func listenSink(t *testing.T) *net.UDPConn {
	t.Helper()
	sink, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.MustParseAddrPort("127.0.0.1:0")))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { sink.Close() })
	return sink
}

func TestPacketPathResolvesTheHostAddressFromItsNodeIDAtEachOpen(t *testing.T) {
	const hostID tailcfg.StableNodeID = "nHost"
	statusReads := []*ipnstate.Status{
		statusWithPeer(hostID, netip.MustParseAddr("100.64.0.7"), netip.MustParseAddr("fd7a:115c:a1e0::7")),
		statusWithPeer(hostID, netip.MustParseAddr("100.64.0.9"), netip.MustParseAddr("fd7a:115c:a1e0::9")),
		statusWithPeer("nSomeoneElse", netip.MustParseAddr("100.64.0.11")),
	}
	sink := listenSink(t)
	var dialed []string
	n := &Node{
		readStatus: func(context.Context) (*ipnstate.Status, error) {
			st := statusReads[0]
			statusReads = statusReads[1:]
			return st, nil
		},
		dialTailnet: func(_ context.Context, network, address string) (net.Conn, error) {
			dialed = append(dialed, network+" "+address)
			return net.DialUDP("udp4", nil, sink.LocalAddr().(*net.UDPAddr))
		},
	}
	t.Cleanup(func() { n.closePacketPaths() })

	var ports []uint16
	for range 2 {
		port, err := n.OpenPacketPath(t.Context(), hostID)
		if err != nil {
			t.Fatalf("OpenPacketPath(%q) = %v", hostID, err)
		}
		ports = append(ports, port)
	}
	if want := []string{"udp 100.64.0.7:47800", "udp 100.64.0.9:47800"}; !slices.Equal(dialed, want) {
		t.Errorf("packet paths dialed %q; want %q", dialed, want)
	}
	if ports[0] == 0 || ports[0] == ports[1] {
		t.Errorf("packet paths got loopback ports %v; want two distinct ports", ports)
	}

	if _, err := n.OpenPacketPath(t.Context(), hostID); !errors.Is(err, ErrPeerNotFound) {
		t.Errorf("OpenPacketPath after the host left = %v; want ErrPeerNotFound", err)
	}
}
