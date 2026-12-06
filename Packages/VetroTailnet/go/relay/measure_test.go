package relay_test

import (
	"bytes"
	"context"
	"net"
	"net/http/httptest"
	"net/netip"
	"path/filepath"
	"testing"
	"time"

	"tailscale.com/ipn/store/mem"
	"tailscale.com/net/netns"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"

	"github.com/comonadhq/vetro/tailnet/relay"
)

const (
	hostRelayPort         = 47800
	tailnetStartWaitLimit = 60 * time.Second
)

func startTestTailnet(t *testing.T, ctx context.Context) (host, client *tsnet.Server) {
	t.Helper()
	t.Setenv("TS_AUTHKEY", "")
	t.Setenv("TS_AUTH_KEY", "")
	netns.SetEnabled(false)
	t.Cleanup(func() { netns.SetEnabled(true) })

	control := &testcontrol.Server{
		DERPMap:        integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1"),
		DNSConfig:      &tailcfg.DNSConfig{Proxied: true},
		MagicDNSDomain: "tail-scale.ts.net",
		Logf:           logger.Discard,
	}
	control.HTTPTestServer = httptest.NewUnstartedServer(control)
	control.HTTPTestServer.Start()
	t.Cleanup(control.HTTPTestServer.Close)

	start := func(hostname string) *tsnet.Server {
		s := &tsnet.Server{
			Dir:        filepath.Join(t.TempDir(), hostname),
			ControlURL: control.HTTPTestServer.URL,
			Hostname:   hostname,
			Store:      new(mem.Store),
			Ephemeral:  true,
			UserLogf:   logger.Discard,
		}
		t.Cleanup(func() { s.Close() })
		if _, err := s.Up(ctx); err != nil {
			t.Fatalf("start node %s: %v", hostname, err)
		}
		return s
	}
	return start("macbook-pro-vetro"), start("iphone-17-pro-vetro")
}

func listenTailnetRelay(t *testing.T, host *tsnet.Server) []net.PacketConn {
	t.Helper()
	hostIP4, hostIP6 := host.TailscaleIPs()
	var listeners []net.PacketConn
	for _, ip := range []netip.Addr{hostIP4, hostIP6} {
		pc, err := host.ListenPacket("udp", netip.AddrPortFrom(ip, hostRelayPort).String())
		if err != nil {
			t.Fatal(err)
		}
		listeners = append(listeners, pc)
	}
	return listeners
}

func dialTailnetRelay(t *testing.T, ctx context.Context, host, client *tsnet.Server, listeners []net.PacketConn) (*relay.Relay, *loopbackTarget, net.Conn) {
	t.Helper()
	target := startTarget(t, true)
	r := startRelay(t, relay.Config{
		Listeners:       listeners,
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        64,
		MaxFlowsPerNode: 4,
		NodeOf:          nodePerAddress,
	})
	hostIP4, _ := host.TailscaleIPs()
	conn, err := client.Dial(ctx, "udp", netip.AddrPortFrom(hostIP4, hostRelayPort).String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	return r, target, conn
}

func TestRelayOverATailnetCarriesADatagramBothWaysAndNamesItsClientNode(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), tailnetStartWaitLimit)
	defer cancel()
	host, client := startTestTailnet(t, ctx)
	clientIP4, _ := client.TailscaleIPs()
	r, target, conn := dialTailnetRelay(t, ctx, host, client, listenTailnetRelay(t, host))

	payload := []byte("vetro relay datagram")
	if _, err := conn.Write(payload); err != nil {
		t.Fatal(err)
	}

	reached := target.next(t)
	if !bytes.Equal(reached.payload, payload) {
		t.Errorf("loopback target got %q; want %q", reached.payload, payload)
	}
	if peer, ok := r.PeerForLoopbackPort(reached.addr.Port()); !ok || peer.Addr() != clientIP4 {
		t.Errorf("PeerForLoopbackPort(%d) = %v, %v; want the client tailnet address %v", reached.addr.Port(), peer, ok, clientIP4)
	}
	if err := conn.SetReadDeadline(time.Now().Add(waitLimit)); err != nil {
		t.Fatal(err)
	}
	echo := make([]byte, 2*len(payload))
	n, err := conn.Read(echo)
	if err != nil {
		t.Fatalf("read the echo through the relay: %v", err)
	}
	if !bytes.Equal(echo[:n], payload) {
		t.Errorf("client got %q back through the relay; want %q", echo[:n], payload)
	}
}
