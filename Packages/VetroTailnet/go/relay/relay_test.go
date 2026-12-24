package relay_test

import (
	"bytes"
	"errors"
	"fmt"
	"maps"
	"net"
	"net/netip"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/comonadhq/vetro/tailnet/relay"
)

const waitLimit = 5 * time.Second

type datagram struct {
	payload []byte
	addr    netip.AddrPort
}

type memPacketConn struct {
	local    netip.AddrPort
	inbound  chan datagram
	outbound chan datagram
	closed   chan struct{}
	once     sync.Once
}

func newMemPacketConn(local string) *memPacketConn {
	return &memPacketConn{
		local:    netip.MustParseAddrPort(local),
		inbound:  make(chan datagram, 64),
		outbound: make(chan datagram, 64),
		closed:   make(chan struct{}),
	}
}

func (c *memPacketConn) ReadFrom(p []byte) (int, net.Addr, error) {
	select {
	case d := <-c.inbound:
		return copy(p, d.payload), net.UDPAddrFromAddrPort(d.addr), nil
	case <-c.closed:
		return 0, nil, net.ErrClosed
	}
}

func (c *memPacketConn) WriteTo(p []byte, addr net.Addr) (int, error) {
	udp, ok := addr.(*net.UDPAddr)
	if !ok {
		return 0, errors.New("memPacketConn: not a UDP address")
	}
	select {
	case c.outbound <- datagram{payload: bytes.Clone(p), addr: udp.AddrPort()}:
		return len(p), nil
	case <-c.closed:
		return 0, net.ErrClosed
	}
}

func (c *memPacketConn) Close() error {
	c.once.Do(func() { close(c.closed) })
	return nil
}

func (c *memPacketConn) LocalAddr() net.Addr              { return net.UDPAddrFromAddrPort(c.local) }
func (c *memPacketConn) SetDeadline(time.Time) error      { return nil }
func (c *memPacketConn) SetReadDeadline(time.Time) error  { return nil }
func (c *memPacketConn) SetWriteDeadline(time.Time) error { return nil }

func (c *memPacketConn) send(from string, payload string) {
	c.sendBytes(from, []byte(payload))
}

func (c *memPacketConn) sendBytes(from string, p []byte) {
	c.inbound <- datagram{payload: p, addr: netip.MustParseAddrPort(from)}
}

func (c *memPacketConn) isClosed() bool {
	select {
	case <-c.closed:
		return true
	default:
		return false
	}
}

func (c *memPacketConn) reply(t *testing.T) datagram {
	t.Helper()
	select {
	case d := <-c.outbound:
		return d
	case <-time.After(waitLimit):
		t.Fatal("no datagram came back to the tailnet listener")
		return datagram{}
	}
}

type loopbackTarget struct {
	conn *net.UDPConn
	seen chan datagram
}

func startTarget(t *testing.T, echo bool) *loopbackTarget {
	t.Helper()
	conn, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.MustParseAddrPort("127.0.0.1:0")))
	if err != nil {
		t.Fatal(err)
	}
	target := &loopbackTarget{conn: conn, seen: make(chan datagram, 64)}
	done := make(chan struct{})
	go func() {
		defer close(done)
		buf := make([]byte, 65535)
		for {
			n, from, err := conn.ReadFromUDPAddrPort(buf)
			if err != nil {
				return
			}
			select {
			case target.seen <- datagram{payload: bytes.Clone(buf[:n]), addr: from}:
			default:
			}
			if echo {
				if _, err := conn.WriteToUDPAddrPort(buf[:n], from); err != nil {
					return
				}
			}
		}
	}()
	t.Cleanup(func() {
		conn.Close()
		<-done
	})
	return target
}

func (l *loopbackTarget) port() uint16 {
	return l.conn.LocalAddr().(*net.UDPAddr).AddrPort().Port()
}

func (l *loopbackTarget) next(t *testing.T) datagram {
	t.Helper()
	select {
	case d := <-l.seen:
		return d
	case <-time.After(waitLimit):
		t.Fatal("no datagram reached the loopback target")
		return datagram{}
	}
}

func startRelay(t *testing.T, cfg relay.Config) *relay.Relay {
	t.Helper()
	r := relay.Start(cfg)
	t.Cleanup(func() { r.Close() })
	return r
}

func nodePerAddress(addr netip.Addr) (string, bool) {
	return addr.String(), true
}

func nodesOf(owner map[netip.Addr]string) func(netip.Addr) (string, bool) {
	return func(addr netip.Addr) (string, bool) {
		node, ok := owner[addr]
		return node, ok
	}
}

func familyListener(addr netip.Addr, tailnet4, tailnet6 *memPacketConn) *memPacketConn {
	if addr.Is6() {
		return tailnet6
	}
	return tailnet4
}

func TestEachTailnetPeerGetsItsOwnLoopbackPortAndItsReplies(t *testing.T) {
	tailnet4 := newMemPacketConn("100.100.7.1:47800")
	tailnet6 := newMemPacketConn("[fd7a:115c:a1e0::1]:47800")
	target := startTarget(t, true)
	r := startRelay(t, relay.Config{
		Listeners:       []net.PacketConn{tailnet4, tailnet6},
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        8,
		MaxFlowsPerNode: 8,
		NodeOf:          nodePerAddress,
	})

	peerA := netip.MustParseAddrPort("100.101.1.1:41000")
	peerB := netip.MustParseAddrPort("[fd7a:115c:a1e0::5]:41001")
	tailnet4.send(peerA.String(), "from-a")
	tailnet6.send(peerB.String(), "from-b")

	portOf := map[string]uint16{}
	for range 2 {
		d := target.next(t)
		portOf[string(d.payload)] = d.addr.Port()
	}
	if portOf["from-a"] == portOf["from-b"] {
		t.Fatalf("both peers share loopback port %d", portOf["from-a"])
	}
	for payload, want := range map[string]netip.AddrPort{"from-a": peerA, "from-b": peerB} {
		got, ok := r.PeerForLoopbackPort(portOf[payload])
		if !ok || got != want {
			t.Errorf("PeerForLoopbackPort(%d) = %v, %v; want %v, true", portOf[payload], got, ok, want)
		}
	}

	if d := tailnet4.reply(t); string(d.payload) != "from-a" || d.addr != peerA {
		t.Errorf("IPv4 listener replied %q to %v; want %q to %v", d.payload, d.addr, "from-a", peerA)
	}
	if d := tailnet6.reply(t); string(d.payload) != "from-b" || d.addr != peerB {
		t.Errorf("IPv6 listener replied %q to %v; want %q to %v", d.payload, d.addr, "from-b", peerB)
	}
}

func TestDatagramBoundariesSurviveTheRoundTrip(t *testing.T) {
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, true)
	startRelay(t, relay.Config{
		Listeners:       []net.PacketConn{tailnet},
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        8,
		MaxFlowsPerNode: 8,
		NodeOf:          nodePerAddress,
	})

	sent := [][]byte{{0x01}, bytes.Repeat([]byte{0x02}, 1232), {0x03, 0x03}}
	for _, p := range sent {
		tailnet.sendBytes("100.101.1.1:41000", p)
	}
	for i, want := range sent {
		if got := target.next(t).payload; !bytes.Equal(got, want) {
			t.Errorf("target datagram %d has %d bytes; want %d", i, len(got), len(want))
		}
	}
	for i, want := range sent {
		if got := tailnet.reply(t).payload; !bytes.Equal(got, want) {
			t.Errorf("reply datagram %d has %d bytes; want %d", i, len(got), len(want))
		}
	}
}

func TestIdleFlowClosesWhileTrafficKeepsItOpenAndItsPeerGetsANewFlowOnReturn(t *testing.T) {
	t.Parallel()
	const idle = 300 * time.Millisecond
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, false)
	r := startRelay(t, relay.Config{
		Listeners:       []net.PacketConn{tailnet},
		LoopbackPort:    target.port(),
		IdleTimeout:     idle,
		MaxFlows:        8,
		MaxFlowsPerNode: 1,
		NodeOf:          nodePerAddress,
	})

	peer := netip.MustParseAddrPort("100.101.1.1:41000")
	tailnet.send(peer.String(), "first")
	port := target.next(t).addr.Port()

	activeUntil := time.Now().Add(2 * idle)
	for time.Now().Before(activeUntil) {
		tailnet.send(peer.String(), "keepalive")
		if got := target.next(t).addr.Port(); got != port {
			t.Fatalf("active flow moved from loopback port %d to %d", port, got)
		}
		time.Sleep(10 * time.Millisecond)
	}
	if got, ok := r.PeerForLoopbackPort(port); !ok || got != peer {
		t.Fatalf("active flow: PeerForLoopbackPort(%d) = %v, %v; want %v, true", port, got, ok, peer)
	}

	deadline := time.Now().Add(waitLimit)
	for {
		if _, ok := r.PeerForLoopbackPort(port); !ok {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("idle flow on loopback port %d stayed open past %v", port, waitLimit)
		}
		time.Sleep(10 * time.Millisecond)
	}

	tailnet.send(peer.String(), "after-idle")
	reopened := target.next(t)
	if string(reopened.payload) != "after-idle" {
		t.Fatalf("target saw %q after the idle close; want %q", reopened.payload, "after-idle")
	}
	if got, ok := r.PeerForLoopbackPort(reopened.addr.Port()); !ok || got != peer {
		t.Errorf("reopened flow: PeerForLoopbackPort(%d) = %v, %v; want %v, true", reopened.addr.Port(), got, ok, peer)
	}
}

func TestFlowCapReplacesHeaviestNodeFlowForANewPeer(t *testing.T) {
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, false)
	r := startRelay(t, relay.Config{
		Listeners:       []net.PacketConn{tailnet},
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        1,
		MaxFlowsPerNode: 1,
		NodeOf:          nodePerAddress,
	})

	tailnet.send("100.101.1.1:41000", "a1")
	first := target.next(t)
	tailnet.send("100.101.1.2:41000", "b1")
	second := target.next(t)

	if string(first.payload) != "a1" || string(second.payload) != "b1" {
		t.Fatalf("target saw %q then %q; want a1 then b1", first.payload, second.payload)
	}
	if _, ok := r.PeerForLoopbackPort(first.addr.Port()); ok && first.addr.Port() != second.addr.Port() {
		t.Errorf("evicted flow on port %d stayed open", first.addr.Port())
	}
	if got, ok := r.PeerForLoopbackPort(second.addr.Port()); !ok || got != netip.MustParseAddrPort("100.101.1.2:41000") {
		t.Errorf("PeerForLoopbackPort(%d) = %v, %v; want 100.101.1.2:41000, true", second.addr.Port(), got, ok)
	}
}

func TestSixteenFourFlowNodesYieldLeastRecentlyUsedFlowToANewNode(t *testing.T) {
	t.Run("[control:relay-global-limit-evicts-heaviest-node]", func(t *testing.T) {
		const fullNodes, flowsPerNode = 16, 4
		tailnet4 := newMemPacketConn("100.100.7.1:47800")
		tailnet6 := newMemPacketConn("[fd7a:115c:a1e0::1]:47800")
		target := startTarget(t, false)
		owner := map[netip.Addr]string{}
		type peerEntry struct {
			peer netip.AddrPort
			node string
		}
		var filled []peerEntry
		for node := range fullNodes {
			name := fmt.Sprintf("node-%d", node)
			v4 := netip.AddrFrom4([4]byte{100, 101, 10, byte(node)})
			v6 := netip.MustParseAddr(fmt.Sprintf("fd7a:115c:a1e0::10:%x", node))
			owner[v4] = name
			owner[v6] = name
			filled = append(filled,
				peerEntry{netip.AddrPortFrom(v4, 41000), name},
				peerEntry{netip.AddrPortFrom(v4, 41001), name},
				peerEntry{netip.AddrPortFrom(v6, 41000), name},
				peerEntry{netip.AddrPortFrom(v6, 41001), name},
			)
		}
		allowed := netip.MustParseAddrPort("100.101.1.1:41000")
		owner[allowed.Addr()] = "allowed"
		r := startRelay(t, relay.Config{
			Listeners:       []net.PacketConn{tailnet4, tailnet6},
			LoopbackPort:    target.port(),
			IdleTimeout:     time.Minute,
			MaxFlows:        fullNodes * flowsPerNode,
			MaxFlowsPerNode: flowsPerNode,
			NodeOf:          nodesOf(owner),
		})

		portOf := map[netip.AddrPort]uint16{}
		for _, entry := range filled {
			familyListener(entry.peer.Addr(), tailnet4, tailnet6).send(entry.peer.String(), entry.peer.String())
			portOf[entry.peer] = target.next(t).addr.Port()
		}
		oldest := filled[0].peer

		tailnet4.send(allowed.String(), "allowed")
		got := target.next(t)
		if string(got.payload) != "allowed" {
			t.Fatalf("target saw %q; want allowed", got.payload)
		}
		if peer, ok := r.PeerForLoopbackPort(got.addr.Port()); !ok || peer != allowed {
			t.Errorf("PeerForLoopbackPort(%d) = %v, %v; want %v, true", got.addr.Port(), peer, ok, allowed)
		}
		if peer, ok := r.PeerForLoopbackPort(portOf[oldest]); ok && peer == oldest {
			t.Errorf("least recently used flow %v stayed open after global limit eviction", oldest)
		}
		held := map[string]int{}
		for _, entry := range filled {
			if peer, ok := r.PeerForLoopbackPort(portOf[entry.peer]); ok && peer == entry.peer {
				held[entry.node]++
			}
		}
		held["allowed"] = 1
		total := 0
		for name, count := range held {
			if count > flowsPerNode {
				t.Errorf("node %s holds %d flows; want <= %d", name, count, flowsPerNode)
			}
			total += count
		}
		if total != fullNodes*flowsPerNode {
			t.Errorf("total open flows = %d; want %d", total, fullNodes*flowsPerNode)
		}
	})
}

func TestGlobalLimitEvictsHeaviestNodeAndKeepsSingleFlowNode(t *testing.T) {
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, false)
	quiet := netip.MustParseAddrPort("100.101.2.1:41000")
	heavyAddr := netip.MustParseAddr("100.101.2.2")
	newPeer := netip.MustParseAddrPort("100.101.2.3:41000")
	r := startRelay(t, relay.Config{
		Listeners:       []net.PacketConn{tailnet},
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        4,
		MaxFlowsPerNode: 4,
		NodeOf:          nodePerAddress,
	})

	tailnet.send(quiet.String(), "quiet")
	quietPort := target.next(t).addr.Port()
	heavyPorts := make([]uint16, 3)
	for i := range 3 {
		peer := netip.AddrPortFrom(heavyAddr, uint16(41000+i))
		tailnet.send(peer.String(), fmt.Sprintf("heavy-%d", i))
		heavyPorts[i] = target.next(t).addr.Port()
	}

	tailnet.send(newPeer.String(), "new")
	got := target.next(t)
	if string(got.payload) != "new" {
		t.Fatalf("target saw %q; want new", got.payload)
	}
	if peer, ok := r.PeerForLoopbackPort(quietPort); !ok || peer != quiet {
		t.Errorf("single-flow node was evicted: PeerForLoopbackPort(%d) = %v, %v", quietPort, peer, ok)
	}
	if peer, ok := r.PeerForLoopbackPort(heavyPorts[0]); ok && peer == netip.AddrPortFrom(heavyAddr, 41000) {
		t.Errorf("oldest flow of heaviest node stayed open")
	}
}

func TestEightFloodingNodesLeaveAFlowForANewPeerAndEachHoldsItsLimitOverBothFamilies(t *testing.T) {
	const deniedNodes, portsPerAddress = 8, 4
	tailnet4 := newMemPacketConn("100.100.7.1:47800")
	tailnet6 := newMemPacketConn("[fd7a:115c:a1e0::1]:47800")
	target := startTarget(t, false)
	denied := map[netip.Addr]string{}
	for node := range deniedNodes {
		name := fmt.Sprintf("denied-%d", node)
		denied[netip.AddrFrom4([4]byte{100, 101, 9, byte(node)})] = name
		denied[netip.MustParseAddr(fmt.Sprintf("fd7a:115c:a1e0::9:%x", node))] = name
	}
	allowed := netip.MustParseAddrPort("100.101.1.1:41000")
	owner := maps.Clone(denied)
	owner[allowed.Addr()] = "allowed"
	r := startRelay(t, relay.Config{
		Listeners:       []net.PacketConn{tailnet4, tailnet6},
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        64,
		MaxFlowsPerNode: 4,
		NodeOf:          nodesOf(owner),
	})

	portsOf := map[string][]uint16{}
	for addr, name := range denied {
		for port := range portsPerAddress {
			familyListener(addr, tailnet4, tailnet6).send(netip.AddrPortFrom(addr, uint16(41000+port)).String(), "flood")
			portsOf[name] = append(portsOf[name], target.next(t).addr.Port())
		}
	}
	tailnet4.send(allowed.String(), "allowed")
	d := target.next(t)

	if string(d.payload) != "allowed" {
		t.Fatalf("target saw %q after the flood; want %q", d.payload, "allowed")
	}
	if got, ok := r.PeerForLoopbackPort(d.addr.Port()); !ok || got != allowed {
		t.Errorf("PeerForLoopbackPort(%d) = %v, %v; want %v, true", d.addr.Port(), got, ok, allowed)
	}
	held := map[string]int{}
	seen := map[uint16]bool{}
	for _, ports := range portsOf {
		for _, port := range ports {
			if seen[port] {
				continue
			}
			seen[port] = true
			if peer, ok := r.PeerForLoopbackPort(port); ok {
				held[owner[peer.Addr()]]++
			}
		}
	}
	for name := range portsOf {
		if held[name] != 4 {
			t.Errorf("node %s holds %d flows over IPv4 and IPv6; want its limit of 4", name, held[name])
		}
	}
}

func TestCloseFlowOfAQuietFlowPassesTheDenialReplyThenClosesOnlyThatFlow(t *testing.T) {
	t.Parallel()
	const deniedDelay = 100 * time.Millisecond
	tailnet4 := newMemPacketConn("100.100.7.1:47800")
	tailnet6 := newMemPacketConn("[fd7a:115c:a1e0::1]:47800")
	target := startTarget(t, false)
	rejected := netip.MustParseAddrPort("100.101.9.9:41000")
	sameNode := netip.MustParseAddrPort("[fd7a:115c:a1e0::9:9]:41000")
	other := netip.MustParseAddrPort("100.101.1.1:41000")
	r := startRelay(t, relay.Config{
		Listeners:        []net.PacketConn{tailnet4, tailnet6},
		LoopbackPort:     target.port(),
		IdleTimeout:      time.Minute,
		DeniedCloseDelay: deniedDelay,
		MaxFlows:         8,
		MaxFlowsPerNode:  4,
		NodeOf:           nodesOf(map[netip.Addr]string{rejected.Addr(): "client", sameNode.Addr(): "client", other.Addr(): "other"}),
	})
	portOf := map[netip.AddrPort]uint16{}
	for _, peer := range []netip.AddrPort{rejected, sameNode, other} {
		familyListener(peer.Addr(), tailnet4, tailnet6).send(peer.String(), peer.String())
		portOf[peer] = target.next(t).addr.Port()
	}
	time.Sleep(3 * deniedDelay)

	r.CloseFlow(portOf[rejected], rejected)
	if _, err := target.conn.WriteToUDPAddrPort([]byte("denied"), netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), portOf[rejected])); err != nil {
		t.Fatal(err)
	}

	if d := tailnet4.reply(t); string(d.payload) != "denied" || d.addr != rejected {
		t.Errorf("IPv4 listener replied %q to %v after CloseFlow; want %q to %v", d.payload, d.addr, "denied", rejected)
	}
	isOpen := func(peer netip.AddrPort) bool {
		_, ok := r.PeerForLoopbackPort(portOf[peer])
		return ok
	}
	deadline := time.Now().Add(waitLimit)
	for isOpen(rejected) && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if isOpen(rejected) || !isOpen(sameNode) || !isOpen(other) {
		t.Errorf("flows of %v, %v, %v open = %v, %v, %v after CloseFlow(%d); want false, true, true",
			rejected, sameNode, other, isOpen(rejected), isOpen(sameNode), isOpen(other), portOf[rejected])
	}
}

func TestCloseFlowClosesThePortOfAPeerThatKeepsSendingWithinTheDeniedDelay(t *testing.T) {
	t.Parallel()
	const deniedDelay, margin = 100 * time.Millisecond, 300 * time.Millisecond
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, false)
	peer := netip.MustParseAddrPort("100.101.9.9:41000")
	r := startRelay(t, relay.Config{
		Listeners:        []net.PacketConn{tailnet},
		LoopbackPort:     target.port(),
		IdleTimeout:      time.Minute,
		DeniedCloseDelay: deniedDelay,
		MaxFlows:         8,
		MaxFlowsPerNode:  4,
		NodeOf:           nodePerAddress,
	})
	tailnet.send(peer.String(), "dial")
	port := target.next(t).addr.Port()

	r.CloseFlow(port, peer)
	closedBy := time.Now().Add(deniedDelay + margin)
	for {
		if _, ok := r.PeerForLoopbackPort(port); !ok {
			break
		}
		if time.Now().After(closedBy) {
			t.Fatalf("the flow on loopback port %d stayed open %v after CloseFlow while its peer sent every 20 ms", port, deniedDelay+margin)
		}
		tailnet.send(peer.String(), "keep sending")
		time.Sleep(20 * time.Millisecond)
	}
}

func TestASecondCloseFlowKeepsTheCloseTimeOfTheFirst(t *testing.T) {
	t.Parallel()
	const deniedDelay, spacing = 200 * time.Millisecond, 50 * time.Millisecond
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, false)
	peer := netip.MustParseAddrPort("100.101.9.9:41000")
	r := startRelay(t, relay.Config{
		Listeners:        []net.PacketConn{tailnet},
		LoopbackPort:     target.port(),
		IdleTimeout:      time.Minute,
		DeniedCloseDelay: deniedDelay,
		MaxFlows:         8,
		MaxFlowsPerNode:  4,
		NodeOf:           nodePerAddress,
	})
	tailnet.send(peer.String(), "dial")
	port := target.next(t).addr.Port()

	r.CloseFlow(port, peer)
	time.Sleep(spacing)
	secondClose := time.Now()
	r.CloseFlow(port, peer)
	deadline := time.Now().Add(waitLimit)
	for {
		if _, ok := r.PeerForLoopbackPort(port); !ok {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("the flow on loopback port %d stayed open past %v", port, waitLimit)
		}
		time.Sleep(5 * time.Millisecond)
	}

	if closedAfterSecond := time.Since(secondClose); closedAfterSecond >= deniedDelay {
		t.Errorf("the flow closed %v after the second CloseFlow; want before %v, at the first CloseFlow plus %v",
			closedAfterSecond, deniedDelay, deniedDelay)
	}
}

func TestCloseFlowForAnIdledOutPeerKeepsTheFlowOfTheNextPeerOnTheSameLoopbackPort(t *testing.T) {
	const idle, deniedDelay, margin = 300 * time.Millisecond, 50 * time.Millisecond, 300 * time.Millisecond
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, false)
	port := freeLoopbackPort(t)
	peerA := netip.MustParseAddrPort("100.101.9.9:41000")
	peerB := netip.MustParseAddrPort("100.101.1.1:41000")
	r := startRelay(t, relay.WithFlowSourcePort(relay.Config{
		Listeners:        []net.PacketConn{tailnet},
		LoopbackPort:     target.port(),
		IdleTimeout:      idle,
		DeniedCloseDelay: deniedDelay,
		MaxFlows:         8,
		MaxFlowsPerNode:  4,
		NodeOf:           nodePerAddress,
	}, port))
	tailnet.send(peerA.String(), "a")
	if got := target.next(t).addr.Port(); got != port {
		t.Fatalf("peer A flow sends from loopback port %d; want %d", got, port)
	}
	acceptedPeer, ok := r.PeerForLoopbackPort(port)
	if !ok || acceptedPeer != peerA {
		t.Fatalf("PeerForLoopbackPort(%d) = %v, %v at accept; want %v, true", port, acceptedPeer, ok, peerA)
	}
	deadline := time.Now().Add(waitLimit)
	for {
		if _, ok := r.PeerForLoopbackPort(port); !ok {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("peer A flow on loopback port %d stayed open past %v", port, waitLimit)
		}
		time.Sleep(10 * time.Millisecond)
	}
	tailnet.send(peerB.String(), "b")
	if got := target.next(t).addr.Port(); got != port {
		t.Fatalf("peer B flow sends from loopback port %d; want %d", got, port)
	}

	r.CloseFlow(port, acceptedPeer)
	keepUntil := time.Now().Add(deniedDelay + margin)
	for time.Now().Before(keepUntil) {
		if got, ok := r.PeerForLoopbackPort(port); !ok || got != peerB {
			t.Fatalf("after a close for peer A, PeerForLoopbackPort(%d) = %v, %v; want %v, true", port, got, ok, peerB)
		}
		tailnet.send(peerB.String(), "keep sending")
		time.Sleep(20 * time.Millisecond)
	}
}

func freeLoopbackPort(t *testing.T) uint16 {
	t.Helper()
	conn, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.MustParseAddrPort("127.0.0.1:0")))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	return conn.LocalAddr().(*net.UDPAddr).AddrPort().Port()
}

func TestANewFlowFromANodeAtItsLimitReplacesItsLeastRecentlyUsedFlow(t *testing.T) {
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, false)
	r := startRelay(t, relay.Config{
		Listeners:       []net.PacketConn{tailnet},
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        8,
		MaxFlowsPerNode: 2,
		NodeOf:          nodePerAddress,
	})
	send := func(from, payload string) uint16 {
		t.Helper()
		tailnet.send(from, payload)
		d := target.next(t)
		if string(d.payload) != payload {
			t.Fatalf("target saw %q; want %q", d.payload, payload)
		}
		return d.addr.Port()
	}

	first := send("100.101.1.1:41000", "dial-1")
	second := send("100.101.1.1:41001", "dial-2")
	if again := send("100.101.1.1:41000", "dial-1-again"); again != first {
		t.Fatalf("dial 1 moved from loopback port %d to %d", first, again)
	}
	third := send("100.101.1.1:41002", "dial-3")

	if _, ok := r.PeerForLoopbackPort(second); ok {
		t.Errorf("the least recently used flow on loopback port %d stayed open", second)
	}
	for port, peer := range map[uint16]string{first: "100.101.1.1:41000", third: "100.101.1.1:41002"} {
		if got, ok := r.PeerForLoopbackPort(port); !ok || got != netip.MustParseAddrPort(peer) {
			t.Errorf("PeerForLoopbackPort(%d) = %v, %v; want %v, true", port, got, ok, peer)
		}
	}
}

func TestSourceOutsideTailnetRangesOrOfNoNodeIsDropped(t *testing.T) {
	tailnet := newMemPacketConn("100.100.7.1:47800")
	target := startTarget(t, false)
	noNode := netip.MustParseAddrPort("100.101.7.7:5000")
	startRelay(t, relay.Config{
		Listeners:       []net.PacketConn{tailnet},
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        8,
		MaxFlowsPerNode: 8,
		NodeOf: func(addr netip.Addr) (string, bool) {
			return addr.String(), addr != noNode.Addr()
		},
	})

	for _, outside := range []string{
		"192.168.1.20:5000",
		"100.63.255.255:5000",
		"100.128.0.0:5000",
		"[fd7a:115c:a1e1::1]:5000",
		"[fd7a:115c:a1df:ffff:ffff:ffff:ffff:ffff]:5000",
	} {
		tailnet.send(outside, "outside "+outside)
	}
	tailnet.send(noNode.String(), "no node")
	insideLow := "100.64.0.0:5000"
	insideHigh := "[fd7a:115c:a1e0:ffff:ffff:ffff:ffff:ffff]:5000"
	tailnet.send(insideLow, "inside")
	tailnet.send(insideHigh, "inside")

	for _, want := range []string{insideLow, insideHigh} {
		d := target.next(t)
		if string(d.payload) != "inside" {
			t.Fatalf("target saw %q before the inside datagram from %s", d.payload, want)
		}
	}
}

func relayGoroutines() int {
	buf := make([]byte, 1<<22)
	n := runtime.Stack(buf, true)
	count := 0
	for _, g := range strings.Split(string(buf[:n]), "\n\n") {
		if strings.Contains(g, "github.com/comonadhq/vetro/tailnet/relay.") {
			count++
		}
	}
	return count
}

func TestCloseStopsEveryRelayGoroutineAndSocket(t *testing.T) {
	tailnet4 := newMemPacketConn("100.100.7.1:47800")
	tailnet6 := newMemPacketConn("[fd7a:115c:a1e0::1]:47800")
	target := startTarget(t, true)
	r := relay.Start(relay.Config{
		Listeners:       []net.PacketConn{tailnet4, tailnet6},
		LoopbackPort:    target.port(),
		IdleTimeout:     time.Minute,
		MaxFlows:        8,
		MaxFlowsPerNode: 8,
		NodeOf:          nodePerAddress,
	})
	tailnet4.send("100.101.1.1:41000", "a")
	tailnet6.send("[fd7a:115c:a1e0::5]:41001", "b")
	flowPorts := []uint16{target.next(t).addr.Port(), target.next(t).addr.Port()}
	tailnet4.reply(t)
	tailnet6.reply(t)
	if relayGoroutines() == 0 {
		t.Fatal("no relay goroutine runs before Close")
	}

	if err := r.Close(); err != nil {
		t.Fatalf("Close() = %v; want nil", err)
	}

	exitDeadline := time.Now().Add(time.Second)
	for relayGoroutines() != 0 && time.Now().Before(exitDeadline) {
		time.Sleep(time.Millisecond)
	}
	if n := relayGoroutines(); n != 0 {
		t.Errorf("%d relay goroutines run after Close; want 0", n)
	}
	for _, port := range flowPorts {
		if peer, ok := r.PeerForLoopbackPort(port); ok {
			t.Errorf("PeerForLoopbackPort(%d) = %v after Close; want no flow", port, peer)
		}
	}
	if !tailnet4.isClosed() || !tailnet6.isClosed() {
		t.Errorf("tailnet listeners closed = %v, %v; want true, true", tailnet4.isClosed(), tailnet6.isClosed())
	}
}
