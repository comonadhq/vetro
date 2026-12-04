package relay

import (
	"errors"
	"net"
	"net/netip"
	"os"
	"sync"
	"sync/atomic"
	"time"
)

const maxDatagramBytes = 65535

var tailnetPrefixes = [...]netip.Prefix{
	netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("fd7a:115c:a1e0::/48"),
}

// Config sets up a Relay. Listeners are tailnet packet listeners, one for
// each address family. The Relay owns them and closes them on Close.
type Config struct {
	Listeners       []net.PacketConn
	LoopbackPort    uint16
	IdleTimeout     time.Duration
	MaxFlows        int
	MaxFlowsPerAddr int
}

// Relay copies datagrams between tailnet peers and 127.0.0.1:LoopbackPort.
// Each peer gets its own loopback UDP socket, so the loopback listener sees
// one local port for each peer. The Relay drops a datagram from outside the
// tailnet ranges, and a datagram from a new peer while MaxFlows flows are open
// or while its tailnet address holds MaxFlowsPerAddr flows.
type Relay struct {
	target          *net.UDPAddr
	idle            time.Duration
	maxFlows        int
	maxFlowsPerAddr int
	listeners       []net.PacketConn
	epoch           time.Time
	wg              sync.WaitGroup

	mu        sync.Mutex
	closed    bool
	firstErr  error
	byPeer    map[netip.AddrPort]*flow
	byPort    map[uint16]*flow
	flowsAddr map[netip.Addr]int
}

type flow struct {
	peer           netip.AddrPort
	peerAddr       net.Addr
	port           uint16
	listener       net.PacketConn
	conn           *net.UDPConn
	lastActivityNs atomic.Int64
}

func Start(cfg Config) *Relay {
	r := &Relay{
		target:          net.UDPAddrFromAddrPort(netip.AddrPortFrom(netip.AddrFrom4([4]byte{127, 0, 0, 1}), cfg.LoopbackPort)),
		idle:            cfg.IdleTimeout,
		maxFlows:        cfg.MaxFlows,
		maxFlowsPerAddr: cfg.MaxFlowsPerAddr,
		listeners:       cfg.Listeners,
		epoch:           time.Now(),
		byPeer:          map[netip.AddrPort]*flow{},
		byPort:          map[uint16]*flow{},
		flowsAddr:       map[netip.Addr]int{},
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
		idleAt := r.epoch.Add(time.Duration(f.lastActivityNs.Load()) + r.idle)
		if !time.Now().Before(idleAt) {
			return
		}
		if err := f.conn.SetReadDeadline(idleAt); err != nil {
			return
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
	defer r.mu.Unlock()
	if f, ok := r.byPeer[peer]; ok {
		return f, true
	}
	if r.closed || len(r.byPeer) >= r.maxFlows || r.flowsAddr[peer.Addr()] >= r.maxFlowsPerAddr {
		return nil, false
	}
	conn, err := net.DialUDP("udp4", nil, r.target)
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
		peerAddr: net.UDPAddrFromAddrPort(peer),
		port:     local.AddrPort().Port(),
		listener: listener,
		conn:     conn,
	}
	r.touch(f)
	r.byPeer[peer] = f
	r.byPort[f.port] = f
	r.flowsAddr[peer.Addr()]++
	r.wg.Add(1)
	go r.readLoopback(f)
	return f, true
}

func (r *Relay) closeFlow(f *flow) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.byPeer[f.peer] == f {
		delete(r.byPeer, f.peer)
		if r.flowsAddr[f.peer.Addr()]--; r.flowsAddr[f.peer.Addr()] == 0 {
			delete(r.flowsAddr, f.peer.Addr())
		}
	}
	if r.byPort[f.port] == f {
		delete(r.byPort, f.port)
	}
	f.conn.Close()
}

func (r *Relay) touch(f *flow) {
	f.lastActivityNs.Store(int64(time.Since(r.epoch)))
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
