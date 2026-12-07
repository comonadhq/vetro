package relay

import (
	"errors"
	"math"
	"net"
	"net/netip"
	"os"
	"sync"
	"sync/atomic"
	"time"
)

const (
	maxDatagramBytes = 65535
	noCloseTime      = math.MaxInt64
)

var tailnetPrefixes = [...]netip.Prefix{
	netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("fd7a:115c:a1e0::/48"),
}

// Config sets up a Relay. Listeners are tailnet packet listeners, one for
// each address family. The Relay owns them and closes them on Close.
// NodeOf names the tailnet node that owns a peer address, or reports false.
// The Relay calls it outside its lock for each datagram of a peer with no flow.
// A flow that CloseFlow marks closes DeniedCloseDelay after the call, and its
// traffic does not delay that close.
type Config struct {
	Listeners        []net.PacketConn
	LoopbackPort     uint16
	IdleTimeout      time.Duration
	DeniedCloseDelay time.Duration
	MaxFlows         int
	MaxFlowsPerNode  int
	NodeOf           func(netip.Addr) (node string, ok bool)

	flowSourcePort uint16
}

// Relay copies datagrams between tailnet peers and 127.0.0.1:LoopbackPort.
// Each peer gets its own loopback UDP socket, so the loopback listener sees
// one local port for each peer. The Relay drops a datagram from outside the
// tailnet ranges or from an address that no node owns. A node holds at most
// MaxFlowsPerNode flows over all of its addresses, and the Relay holds at most
// MaxFlows. At MaxFlowsPerNode, a peer replaces the least recently used flow of
// its own node. At MaxFlows, a peer below MaxFlowsPerNode replaces the least
// recently used flow of a node holding the most flows.
type Relay struct {
	target          *net.UDPAddr
	flowSource      *net.UDPAddr
	idle            time.Duration
	deniedDelay     time.Duration
	maxFlows        int
	maxFlowsPerNode int
	nodeOf          func(netip.Addr) (string, bool)
	listeners       []net.PacketConn
	epoch           time.Time
	wg              sync.WaitGroup

	useClock atomic.Uint64

	mu        sync.Mutex
	closed    bool
	firstErr  error
	byPeer    map[netip.AddrPort]*flow
	byPort    map[uint16]*flow
	flowsNode map[string]int
}

type flow struct {
	peer           netip.AddrPort
	node           string
	peerAddr       net.Addr
	port           uint16
	listener       net.PacketConn
	conn           *net.UDPConn
	closeAtNs      atomic.Int64
	lastActivityNs atomic.Int64
	lastUse        atomic.Uint64
}

func Start(cfg Config) *Relay {
	loopback := netip.AddrFrom4([4]byte{127, 0, 0, 1})
	r := &Relay{
		target:          net.UDPAddrFromAddrPort(netip.AddrPortFrom(loopback, cfg.LoopbackPort)),
		flowSource:      net.UDPAddrFromAddrPort(netip.AddrPortFrom(loopback, cfg.flowSourcePort)),
		idle:            cfg.IdleTimeout,
		deniedDelay:     cfg.DeniedCloseDelay,
		maxFlows:        cfg.MaxFlows,
		maxFlowsPerNode: cfg.MaxFlowsPerNode,
		nodeOf:          cfg.NodeOf,
		listeners:       cfg.Listeners,
		epoch:           time.Now(),
		byPeer:          map[netip.AddrPort]*flow{},
		byPort:          map[uint16]*flow{},
		flowsNode:       map[string]int{},
	}
	for _, listener := range cfg.Listeners {
		r.wg.Add(1)
		go r.readTailnet(listener)
	}
	return r
}

// PeerForLoopbackPort returns the tailnet peer whose flow uses the given
// local port of its loopback socket.
func (r *Relay) PeerForLoopbackPort(port uint16) (netip.AddrPort, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	f, ok := r.byPort[port]
	if !ok {
		return netip.AddrPort{}, false
	}
	return f.peer, true
}

// CloseFlow closes the flow of peer that uses the given local port of its
// loopback socket DeniedCloseDelay after the first call. Until then the flow
// carries datagrams in both directions, such as a denial reply, and that
// traffic does not delay the close. Each other flow stays open. A port with no
// flow, or with the flow of another peer, is a no-op.
func (r *Relay) CloseFlow(port uint16, peer netip.AddrPort) {
	r.mu.Lock()
	defer r.mu.Unlock()
	f, ok := r.byPort[port]
	if !ok || f.peer != peer {
		return
	}
	if f.closeAtNs.CompareAndSwap(noCloseTime, int64(time.Since(r.epoch)+r.deniedDelay)) {
		_ = f.conn.SetReadDeadline(time.Now())
	}
}

// Close closes each listener and loopback socket and waits for each relay
// goroutine to stop. It returns the first listener read error before Close.
func (r *Relay) Close() error {
	r.mu.Lock()
	r.closed = true
	for _, listener := range r.listeners {
		listener.Close()
	}
	for _, f := range r.byPeer {
		f.conn.Close()
	}
	r.mu.Unlock()
	r.wg.Wait()

	r.mu.Lock()
	defer r.mu.Unlock()
	return r.firstErr
}

func (r *Relay) readTailnet(listener net.PacketConn) {
	defer r.wg.Done()
	buf := make([]byte, maxDatagramBytes)
	for {
		n, from, err := listener.ReadFrom(buf)
		if err != nil {
			r.recordReadError(err)
			return
		}
		peer, ok := tailnetPeer(from)
		if !ok {
			continue
		}
		f, ok := r.flowFor(peer, listener)
		if !ok {
			continue
		}
		r.touch(f)
		_, _ = f.conn.Write(buf[:n])
	}
}

func (r *Relay) readLoopback(f *flow) {
	defer r.wg.Done()
	defer r.closeFlow(f)
	buf := make([]byte, maxDatagramBytes)
	for {
		closeAtNs := f.closeAtNs.Load()
		closeAt := r.epoch.Add(time.Duration(min(f.lastActivityNs.Load()+int64(r.idle), closeAtNs)))
		if !time.Now().Before(closeAt) {
			return
		}
		if err := f.conn.SetReadDeadline(closeAt); err != nil {
			return
		}
		if f.closeAtNs.Load() != closeAtNs {
			continue
		}
		n, err := f.conn.Read(buf)
		if errors.Is(err, os.ErrDeadlineExceeded) {
			continue
		}
		if err != nil {
			return
		}
		r.touch(f)
		if _, err := f.listener.WriteTo(buf[:n], f.peerAddr); errors.Is(err, net.ErrClosed) {
			return
		}
	}
}

func (r *Relay) flowFor(peer netip.AddrPort, listener net.PacketConn) (*flow, bool) {
	r.mu.Lock()
	open, ok := r.byPeer[peer]
	r.mu.Unlock()
	if ok {
		return open, true
	}
	node, ok := r.nodeOf(peer.Addr())
	if !ok {
		return nil, false
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if f, ok := r.byPeer[peer]; ok {
		return f, true
	}
	if r.closed {
		return nil, false
	}
	if r.flowsNode[node] >= r.maxFlowsPerNode {
		oldest := r.leastRecentlyUsedFlowLocked(node)
		if oldest == nil {
			return nil, false
		}
		r.forgetFlowLocked(oldest)
		oldest.conn.Close()
	} else if len(r.byPeer) >= r.maxFlows {
		oldest := r.evictionCandidateLocked(node)
		if oldest == nil {
			return nil, false
		}
		r.forgetFlowLocked(oldest)
		oldest.conn.Close()
	}
	conn, err := net.DialUDP("udp4", r.flowSource, r.target)
	if err != nil {
		return nil, false
	}
	local, ok := conn.LocalAddr().(*net.UDPAddr)
	if !ok {
		conn.Close()
		return nil, false
	}
	f := &flow{
		peer:     peer,
		node:     node,
		peerAddr: net.UDPAddrFromAddrPort(peer),
		port:     local.AddrPort().Port(),
		listener: listener,
		conn:     conn,
	}
	f.closeAtNs.Store(noCloseTime)
	r.touch(f)
	r.byPeer[peer] = f
	r.byPort[f.port] = f
	r.flowsNode[node]++
	r.wg.Add(1)
	go r.readLoopback(f)
	return f, true
}

func (r *Relay) closeFlow(f *flow) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.forgetFlowLocked(f)
	f.conn.Close()
}

func (r *Relay) forgetFlowLocked(f *flow) {
	if r.byPeer[f.peer] == f {
		delete(r.byPeer, f.peer)
		if r.flowsNode[f.node]--; r.flowsNode[f.node] == 0 {
			delete(r.flowsNode, f.node)
		}
	}
	if r.byPort[f.port] == f {
		delete(r.byPort, f.port)
	}
}

func (r *Relay) evictionCandidateLocked(node string) *flow {
	maxCount := 0
	for _, count := range r.flowsNode {
		if count > maxCount {
			maxCount = count
		}
	}
	if maxCount == 0 {
		return nil
	}
	if r.flowsNode[node] >= maxCount {
		return r.leastRecentlyUsedFlowLocked(node)
	}
	var oldest *flow
	for _, f := range r.byPeer {
		if r.flowsNode[f.node] == maxCount && (oldest == nil || f.lastUse.Load() < oldest.lastUse.Load()) {
			oldest = f
		}
	}
	return oldest
}

func (r *Relay) leastRecentlyUsedFlowLocked(node string) *flow {
	var oldest *flow
	for _, f := range r.byPeer {
		if f.node == node && (oldest == nil || f.lastUse.Load() < oldest.lastUse.Load()) {
			oldest = f
		}
	}
	return oldest
}

func (r *Relay) touch(f *flow) {
	f.lastActivityNs.Store(int64(time.Since(r.epoch)))
	f.lastUse.Store(r.useClock.Add(1))
}

func (r *Relay) recordReadError(err error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if !r.closed && r.firstErr == nil {
		r.firstErr = err
	}
}

func tailnetPeer(from net.Addr) (netip.AddrPort, bool) {
	udp, ok := from.(*net.UDPAddr)
	if !ok {
		return netip.AddrPort{}, false
	}
	peer := netip.AddrPortFrom(udp.AddrPort().Addr().Unmap(), udp.AddrPort().Port())
	for _, prefix := range tailnetPrefixes {
		if prefix.Contains(peer.Addr()) {
			return peer, true
		}
	}
	return netip.AddrPort{}, false
}
