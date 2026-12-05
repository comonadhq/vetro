package node

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"maps"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"tailscale.com/ipn"
	"tailscale.com/net/netns"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"
)

const liveWaitLimit = 30 * time.Second

func startControl(t *testing.T, configure func(*testcontrol.Server)) *testcontrol.Server {
	t.Helper()
	netns.SetEnabled(false)
	t.Cleanup(func() { netns.SetEnabled(true) })
	control := &testcontrol.Server{
		DERPMap:        integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1"),
		DNSConfig:      &tailcfg.DNSConfig{Proxied: true},
		MagicDNSDomain: "tail-scale.ts.net",
		Logf:           logger.Discard,
	}
	if configure != nil {
		configure(control)
	}
	control.HTTPTestServer = httptest.NewUnstartedServer(control)
	control.HTTPTestServer.Start()
	t.Cleanup(control.HTTPTestServer.Close)
	return control
}

func startNode(t *testing.T, control *testcontrol.Server, hostname string) *Node {
	t.Helper()
	var stateKey [32]byte
	rand.Read(stateKey[:])
	n, err := New(Config{
		Hostname:   hostname,
		Dir:        filepath.Join(t.TempDir(), hostname),
		StateKey:   stateKey,
		ControlURL: control.BaseURL(),
	})
	if err != nil {
		t.Fatalf("New(%s) = %v", hostname, err)
	}
	t.Cleanup(func() { n.Close() })
	if err := n.Start(); err != nil {
		t.Fatalf("Start(%s) = %v", hostname, err)
	}
	return n
}

func awaitStatus(t *testing.T, n *Node, want string, reached func(Status) bool) Status {
	t.Helper()
	deadline := time.Now().Add(liveWaitLimit)
	for {
		st, err := n.Status(t.Context())
		if err == nil && reached(st) {
			return st
		}
		if time.Now().After(deadline) {
			t.Fatalf("node never reached %s within %v: last status %+v, error %v", want, liveWaitLimit, st, err)
		}
		time.Sleep(50 * time.Millisecond)
	}
}

func awaitRunning(t *testing.T, n *Node) Self {
	t.Helper()
	st := awaitStatus(t, n, "Running", func(st Status) bool {
		return st.BackendState == "Running" && st.Self != nil && len(st.Self.Addresses) > 0
	})
	return *st.Self
}

func peerOf(st Status, id string) (Peer, bool) {
	i := slices.IndexFunc(st.Peers, func(p Peer) bool { return p.StableNodeID == id })
	if i < 0 {
		return Peer{}, false
	}
	return st.Peers[i], true
}

func awaitPeer(t *testing.T, n *Node, id string) {
	t.Helper()
	awaitStatus(t, n, "a peer "+id, func(st Status) bool {
		_, ok := peerOf(st, id)
		return ok
	})
}

type loopbackEcho struct {
	port    uint16
	sources chan uint16
}

func startLoopbackEcho(t *testing.T) loopbackEcho {
	t.Helper()
	conn, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.MustParseAddrPort("127.0.0.1:0")))
	if err != nil {
		t.Fatal(err)
	}
	echo := loopbackEcho{port: conn.LocalAddr().(*net.UDPAddr).AddrPort().Port(), sources: make(chan uint16, 64)}
	done := make(chan struct{})
	go func() {
		defer close(done)
		buf := make([]byte, maxDatagramBytes)
		for {
			n, from, err := conn.ReadFromUDPAddrPort(buf)
			if err != nil {
				return
			}
			select {
			case echo.sources <- from.Port():
			default:
			}
			if _, err := conn.WriteToUDPAddrPort(buf[:n], from); err != nil {
				return
			}
		}
	}()
	t.Cleanup(func() {
		conn.Close()
		<-done
	})
	return echo
}

func roundTrip(t *testing.T, conn net.Conn, frame string) {
	t.Helper()
	buf := make([]byte, maxDatagramBytes)
	for range 20 {
		if _, err := conn.Write([]byte(frame)); err != nil {
			t.Fatal(err)
		}
		if err := conn.SetReadDeadline(time.Now().Add(500 * time.Millisecond)); err != nil {
			t.Fatal(err)
		}
		for {
			n, err := conn.Read(buf)
			if err != nil {
				break
			}
			if string(buf[:n]) == frame {
				return
			}
		}
	}
	t.Fatalf("frame %q never came back through the packet path", frame)
}

func TestClientPacketPathCarriesDatagramsThroughTheHostRelay(t *testing.T) {
	control := startControl(t, nil)
	host := startNode(t, control, "macbook-pro-vetro")
	client := startNode(t, control, "iphone-17-pro-vetro")
	hostSelf, clientSelf := awaitRunning(t, host), awaitRunning(t, client)
	awaitPeer(t, client, hostSelf.StableNodeID)

	echo := startLoopbackEcho(t)
	if err := host.StartRelay(HostRelayPort, echo.port); err != nil {
		t.Fatalf("StartRelay = %v", err)
	}
	port, err := client.OpenPacketPath(t.Context(), tailcfg.StableNodeID(hostSelf.StableNodeID))
	if err != nil {
		t.Fatalf("OpenPacketPath(%s) = %v", hostSelf.StableNodeID, err)
	}
	app, err := net.DialUDP("udp4", nil, net.UDPAddrFromAddrPort(netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), port)))
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()

	for _, frame := range []string{"frame-1", "frame-2", "frame-3"} {
		roundTrip(t, app, frame)
	}

	flowPort := <-echo.sources
	source, ok := host.RelaySource(flowPort)
	if !ok || source.Addr().String() != clientSelf.Addresses[0] {
		t.Fatalf("RelaySource(%d) = %v, %v; want the client tailnet address %s", flowPort, source, ok, clientSelf.Addresses[0])
	}
	who, err := host.Whois(t.Context(), source.String())
	if err != nil {
		t.Fatalf("Whois(%s) = %v", source, err)
	}
	if who.Node.StableID != clientSelf.StableNodeID || who.UserProfile.LoginName != clientSelf.LoginName {
		t.Errorf("Whois(%s) = node %q, login %q; want node %q, login %q",
			source, who.Node.StableID, who.UserProfile.LoginName, clientSelf.StableNodeID, clientSelf.LoginName)
	}
}

func TestWhoisOfAnAddressThatNoNodeOwnsGivesErrPeerNotFound(t *testing.T) {
	control := startControl(t, nil)
	host := startNode(t, control, "macbook-pro-vetro")
	awaitRunning(t, host)

	if _, err := host.Whois(t.Context(), "100.64.0.9"); !errors.Is(err, ErrPeerNotFound) {
		t.Errorf("Whois(100.64.0.9) = %v; want ErrPeerNotFound", err)
	}
}

func TestSixteenClientPacketPathsInARowToOneHostEachGetTheirReply(t *testing.T) {
	const burstDials = 16
	control := startControl(t, nil)
	host := startNode(t, control, "macbook-pro-vetro")
	client := startNode(t, control, "iphone-17-pro-vetro")
	hostID := awaitRunning(t, host).StableNodeID
	awaitRunning(t, client)
	awaitPeer(t, client, hostID)
	echo := startLoopbackEcho(t)
	if err := host.StartRelay(HostRelayPort, echo.port); err != nil {
		t.Fatalf("StartRelay = %v", err)
	}

	for dial := range burstDials {
		port, err := client.OpenPacketPath(t.Context(), tailcfg.StableNodeID(hostID))
		if err != nil {
			t.Fatalf("dial %d: OpenPacketPath(%s) = %v", dial, hostID, err)
		}
		app := dialLoopback(t, port)
		roundTrip(t, app, fmt.Sprintf("dial-%d", dial))
		app.Close()
		client.ClosePacketPath(port)
	}
}

func TestOneClientNodeHoldsFourRelayFlowsOverIPv4AndIPv6UntilTheHostClosesThem(t *testing.T) {
	const socketsPerFamily = 4
	control := startControl(t, nil)
	host := startNode(t, control, "macbook-pro-vetro")
	client := startNode(t, control, "iphone-17-pro-vetro")
	hostSelf, clientSelf := awaitRunning(t, host), awaitRunning(t, client)
	awaitPeer(t, client, hostSelf.StableNodeID)
	if len(hostSelf.Addresses) != 2 || len(clientSelf.Addresses) != 2 {
		t.Fatalf("host addresses %q, client addresses %q; want an IPv4 and an IPv6 address each", hostSelf.Addresses, clientSelf.Addresses)
	}
	echo := startLoopbackEcho(t)
	if err := host.StartRelay(HostRelayPort, echo.port); err != nil {
		t.Fatalf("StartRelay = %v", err)
	}

	openedFlowSources := map[netip.AddrPort]bool{}
	flowPorts := map[uint16]bool{}
	for socket := range socketsPerFamily {
		for _, hostAddr := range hostSelf.Addresses {
			conn, err := client.dialTailnet(t.Context(), "udp", netip.AddrPortFrom(netip.MustParseAddr(hostAddr), HostRelayPort).String())
			if err != nil {
				t.Fatalf("dial %s: %v", hostAddr, err)
			}
			defer conn.Close()
			roundTrip(t, conn, fmt.Sprintf("%s-%d", hostAddr, socket))
			for len(echo.sources) > 0 {
				port := <-echo.sources
				flowPorts[port] = true
				if source, ok := host.RelaySource(port); ok {
					openedFlowSources[source] = true
				}
			}
		}
	}
	openFlows := func() (open []netip.Addr) {
		for port := range flowPorts {
			if source, ok := host.RelaySource(port); ok {
				open = append(open, source.Addr())
			}
		}
		return open
	}
	open := openFlows()

	if len(openedFlowSources) != 2*socketsPerFamily || len(open) != relayMaxFlowsPerNode ||
		!slices.ContainsFunc(open, netip.Addr.Is4) || !slices.ContainsFunc(open, netip.Addr.Is6) {
		t.Fatalf("the client node opened %d flows and holds %d from %v; want %d opened and %d held over both families",
			len(openedFlowSources), len(open), open, 2*socketsPerFamily, relayMaxFlowsPerNode)
	}
	for port := range flowPorts {
		if source, ok := host.RelaySource(port); ok {
			host.CloseRelayFlow(port, source)
		}
	}
	deadline := time.Now().Add(liveWaitLimit)
	for len(openFlows()) != 0 && time.Now().Before(deadline) {
		time.Sleep(50 * time.Millisecond)
	}
	if open := openFlows(); len(open) != 0 {
		t.Errorf("after CloseRelayFlow on each flow port the client node holds flows from %v; want none", open)
	}
}

func TestPingByStableNodeIDGivesTheNextStatusAPathAddress(t *testing.T) {
	control := startControl(t, nil)
	host := startNode(t, control, "macbook-pro-vetro")
	client := startNode(t, control, "iphone-17-pro-vetro")
	hostID := awaitRunning(t, host).StableNodeID
	awaitRunning(t, client)
	awaitPeer(t, client, hostID)

	deadline := time.Now().Add(liveWaitLimit)
	for pings := 1; ; pings++ {
		result, err := client.Ping(t.Context(), tailcfg.StableNodeID(hostID))
		if err != nil {
			t.Fatalf("Ping(%s) = %v", hostID, err)
		}
		st, err := client.Status(t.Context())
		if err != nil {
			t.Fatal(err)
		}
		peer, _ := peerOf(st, hostID)
		if result.Kind == PingReply && (peer.CurrentAddress != nil || peer.PeerRelayAddress != nil) {
			if peer.LastPing == nil || *peer.LastPing != result {
				t.Errorf("status lastPing = %+v; want the ping result %+v", peer.LastPing, result)
			}
			t.Logf("ping %d gave %+v and a path address in the next status", pings, result)
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("after %d pings the host peer has no path address: ping %+v, peer %+v", pings, result, peer)
		}
	}
}

var privateKeyText = regexp.MustCompile(`privkey:[0-9a-f]{64}`)

func plaintextNeedles(t *testing.T, entries map[ipn.StateKey][]byte) [][]byte {
	t.Helper()
	var needles [][]byte
	keyTexts := 0
	for id, value := range entries {
		needles = append(needles, []byte(`"`+string(id)+`"`))
		if len(value) >= 16 {
			needles = append(needles, value, []byte(base64.StdEncoding.EncodeToString(value)))
		}
		for _, text := range privateKeyText.FindAll(value, -1) {
			needles = append(needles, text)
			keyTexts++
		}
	}
	if keyTexts < 2 {
		t.Fatalf("the store holds %d private key texts; want the machine key and the node key", keyTexts)
	}
	return needles
}

func plaintextHits(t *testing.T, dir string, needles [][]byte) []string {
	t.Helper()
	var hits []string
	err := filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
		if err != nil || !d.Type().IsRegular() {
			return err
		}
		content, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		for _, needle := range needles {
			if bytes.Contains(content, needle) {
				hits = append(hits, filepath.Base(path)+" holds "+string(needle[:min(len(needle), 24)]))
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return hits
}

func TestNodeStateOnDiskIsCiphertext(t *testing.T) {
	control := startControl(t, nil)
	n := startNode(t, control, "macbook-pro-vetro")
	awaitRunning(t, n)
	sealed, ok := n.server.Store.(*sealedStateStore)
	if !ok {
		t.Fatalf("node store is %T; want *sealedStateStore", n.server.Store)
	}
	sealed.mu.Lock()
	entries := maps.Clone(sealed.state)
	sealed.mu.Unlock()

	if hits := plaintextHits(t, n.server.Dir, plaintextNeedles(t, entries)); len(hits) != 0 {
		t.Errorf("the node state directory holds plaintext state: %q", hits)
	}

	plainDir := filepath.Join(t.TempDir(), "plain-store")
	plain := &tsnet.Server{Dir: plainDir, ControlURL: control.BaseURL(), Hostname: "plain-store", Logf: logger.Discard, UserLogf: logger.Discard}
	t.Cleanup(func() { plain.Close() })
	ctx, cancel := context.WithTimeout(t.Context(), liveWaitLimit)
	defer cancel()
	if _, err := plain.Up(ctx); err != nil {
		t.Fatal(err)
	}
	plainJSON, err := os.ReadFile(filepath.Join(plainDir, "tailscaled.state"))
	if err != nil {
		t.Fatal(err)
	}
	var plainEntries map[ipn.StateKey][]byte
	if err := json.Unmarshal(plainJSON, &plainEntries); err != nil {
		t.Fatal(err)
	}
	if hits := plaintextHits(t, plainDir, plaintextNeedles(t, plainEntries)); len(hits) == 0 {
		t.Error("positive control: the scan finds no plaintext in a plain file store")
	}
}

type registerRecorder struct {
	mu        sync.Mutex
	registers int
	authKeys  []string
}

func (r *registerRecorder) record(req *http.Request) (int, string, string) {
	if req.URL.Path != "/machine/register" {
		return 0, "", ""
	}
	body, err := io.ReadAll(req.Body)
	if err != nil {
		return http.StatusBadRequest, "", err.Error()
	}
	req.Body = io.NopCloser(bytes.NewReader(body))
	var register tailcfg.RegisterRequest
	if err := json.Unmarshal(body, &register); err != nil {
		return http.StatusBadRequest, "", err.Error()
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.registers++
	if register.Auth != nil && register.Auth.AuthKey != "" {
		r.authKeys = append(r.authKeys, register.Auth.AuthKey)
	}
	return 0, "", ""
}

func (r *registerRecorder) snapshot() (int, []string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.registers, slices.Clone(r.authKeys)
}

func TestAuthKeyInTheEnvironmentNeverRegistersTheNode(t *testing.T) {
	const environmentAuthKey = "tskey-auth-kVetroTest-0123456789abcdef"
	for _, variable := range []string{"TS_AUTHKEY", "TS_AUTH_KEY", "TS_CLIENT_SECRET"} {
		t.Run(variable, func(t *testing.T) {
			recorder := &registerRecorder{}
			control := startControl(t, func(c *testcontrol.Server) {
				c.RequireAuth = true
				c.MaybeRejectRequest = recorder.record
			})
			t.Setenv(variable, environmentAuthKey)

			n := startNode(t, control, "iphone-17-pro-vetro")
			st := awaitStatus(t, n, "a sign-in URL", func(st Status) bool { return st.SignInURL != nil })

			if st.BackendState != "NeedsLogin" || !strings.HasPrefix(*st.SignInURL, control.BaseURL()+"/auth/") {
				t.Errorf("status = %s, sign-in URL %q; want NeedsLogin with a sign-in URL of the control", st.BackendState, *st.SignInURL)
			}
			if registers, keys := recorder.snapshot(); registers == 0 || len(keys) != 0 {
				t.Errorf("control saw %d register requests with auth keys %q; want at least 1 with none", registers, keys)
			}

			t.Setenv(variable, environmentAuthKey)
			stock := &tsnet.Server{
				Dir:        filepath.Join(t.TempDir(), "stock-auth-key"),
				ControlURL: control.BaseURL(),
				Hostname:   "stock-auth-key",
				Logf:       logger.Discard,
				UserLogf:   logger.Discard,
			}
			t.Cleanup(func() { stock.Close() })
			if err := stock.Start(); err != nil {
				t.Fatal(err)
			}
			deadline := time.Now().Add(liveWaitLimit)
			for {
				if _, keys := recorder.snapshot(); slices.Contains(keys, environmentAuthKey) {
					return
				}
				if time.Now().After(deadline) {
					t.Fatalf("positive control: the recorder never saw the %s auth key of a stock node", variable)
				}
				time.Sleep(50 * time.Millisecond)
			}
		})
	}
}
