package node

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"slices"
	"testing"
	"time"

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

func dialLoopback(t *testing.T, port uint16) *net.UDPConn {
	t.Helper()
	conn, err := net.DialUDP("udp4", nil, net.UDPAddrFromAddrPort(netip.AddrPortFrom(loopbackAddr, port)))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	return conn
}

func sendDatagram(t *testing.T, conn *net.UDPConn, payload string) {
	t.Helper()
	if _, err := conn.Write([]byte(payload)); err != nil {
		t.Fatal(err)
	}
}

func receiveDatagram(t *testing.T, conn *net.UDPConn) (string, netip.AddrPort) {
	t.Helper()
	if err := conn.SetReadDeadline(time.Now().Add(liveWaitLimit)); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, maxDatagramBytes)
	n, from, err := conn.ReadFromUDPAddrPort(buf)
	if err != nil {
		t.Fatalf("no datagram reached %v: %v", conn.LocalAddr(), err)
	}
	return string(buf[:n]), from
}

func TestASecondLoopbackSenderCannotTakeTheReplyPathFromTheFirst(t *testing.T) {
	host := listenSink(t)
	tailnet, err := net.DialUDP("udp4", nil, host.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatal(err)
	}
	path, err := openPacketPath(tailnet)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(path.close)
	app := dialLoopback(t, path.port)
	intruder := listenSink(t)
	pathAddr := netip.AddrPortFrom(loopbackAddr, path.port)
	sendFromIntruder := func(payload string) {
		t.Helper()
		if _, err := intruder.WriteToUDPAddrPort([]byte(payload), pathAddr); err != nil {
			t.Fatal(err)
		}
	}

	sendDatagram(t, app, "app-1")
	got, clientPath := receiveDatagram(t, host)
	if got != "app-1" {
		t.Fatalf("host got %q; want %q", got, "app-1")
	}
	sendFromIntruder("intruder-1")
	sendDatagram(t, app, "app-2")
	if got, _ := receiveDatagram(t, host); got != "app-2" {
		t.Fatalf("host got %q after a second loopback sender; want only the first sender's %q", got, "app-2")
	}

	sendFromIntruder("intruder-2")
	for i := range 50 {
		reply := fmt.Sprintf("reply-%d", i)
		if _, err := host.WriteToUDPAddrPort([]byte(reply), clientPath); err != nil {
			t.Fatal(err)
		}
		if got, _ := receiveDatagram(t, app); got != reply {
			t.Fatalf("first loopback sender got %q; want %q", got, reply)
		}
	}
	marker := dialLoopback(t, intruder.LocalAddr().(*net.UDPAddr).AddrPort().Port())
	sendDatagram(t, marker, "marker")
	if got, _ := receiveDatagram(t, intruder); got != "marker" {
		t.Errorf("second loopback sender got %q before the marker; want no reply", got)
	}
}

func TestOneHundredPacketPathOpensAndClosesLeaveNoPathInTheNode(t *testing.T) {
	const hostID tailcfg.StableNodeID = "nHost"
	sink := listenSink(t)
	n := &Node{
		readStatus: func(context.Context) (*ipnstate.Status, error) {
			return statusWithPeer(hostID, netip.MustParseAddr("100.64.0.7")), nil
		},
		dialTailnet: func(context.Context, string, string) (net.Conn, error) {
			return net.DialUDP("udp4", nil, sink.LocalAddr().(*net.UDPAddr))
		},
	}
	t.Cleanup(n.closePacketPaths)

	for i := range 100 {
		port, err := n.OpenPacketPath(t.Context(), hostID)
		if err != nil {
			t.Fatalf("open %d: OpenPacketPath(%q) = %v", i, hostID, err)
		}
		n.ClosePacketPath(port)
		rebound, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.AddrPortFrom(loopbackAddr, port)))
		if err != nil {
			t.Fatalf("close %d: the loopback port %d of the closed path is still bound: %v", i, port, err)
		}
		rebound.Close()
	}

	n.mu.Lock()
	defer n.mu.Unlock()
	if len(n.paths) != 0 {
		t.Errorf("after 100 opens and closes the node holds %d packet paths; want 0", len(n.paths))
	}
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
