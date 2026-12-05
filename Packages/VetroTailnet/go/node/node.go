package node

import (
	"cmp"
	"context"
	"errors"
	"fmt"
	"maps"
	"net"
	"net/netip"
	"os"
	"slices"
	"sync"
	"time"

	"tailscale.com/client/local"
	"tailscale.com/envknob"
	"tailscale.com/feature/buildfeatures"
	"tailscale.com/ipn"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
	"tailscale.com/types/logger"

	"github.com/comonadhq/vetro/tailnet/relay"
)

const (
	HostRelayPort         = 47800
	pingTimeout           = 5 * time.Second
	relayIdleTimeout      = 60 * time.Second
	relayDeniedCloseDelay = 2 * time.Second
	relayMaxFlows         = 64
	relayMaxFlowsPerNode  = 4
	relayNodeWhoisTimeout = 2 * time.Second
)

var (
	ErrInvalidConfig          = errors.New("node: invalid config")
	ErrPlaintextFeatureLinked = errors.New("node: this build keeps a tsnet feature that writes plaintext to the state directory; build with the tags in Packages/VetroTailnet/go/build-tags")
	ErrNotStarted             = errors.New("node: not started")
	ErrClosed                 = errors.New("node: closed")
	ErrPeerNotFound           = errors.New("node: no such peer")
	ErrRelayRunning           = errors.New("node: relay already runs")
	ErrNoTailnetAddress       = errors.New("node: no tailnet address yet")
)

var plaintextDiskFeatures = []struct {
	omitTag string
	linked  bool
}{
	{"ts_omit_logtail", buildfeatures.HasLogTail},
	{"ts_omit_cachenetmap", buildfeatures.HasCacheNetMap},
	{"ts_omit_favorites", buildfeatures.HasFavorites},
	{"ts_omit_serviceclientprefs", buildfeatures.HasServiceClientPrefs},
}

// Config sets up a Node. An empty ControlURL selects the Tailscale control plane.
type Config struct {
	Hostname   string
	Dir        string
	StateKey   [32]byte
	ControlURL string
}

// Node is one Tailnet Node. Its state lives in Dir, sealed under StateKey.
type Node struct {
	server      *tsnet.Server
	readStatus  func(context.Context) (*ipnstate.Status, error)
	dialTailnet func(ctx context.Context, network, address string) (net.Conn, error)

	mu     sync.Mutex
	client *local.Client
	closed bool
	pings  map[tailcfg.StableNodeID]PingResult
	relay  *relay.Relay
	paths  []*packetPath
}

func New(cfg Config) (*Node, error) {
	if cfg.Hostname == "" || cfg.Dir == "" {
		return nil, fmt.Errorf("%w: a node needs a hostname and a state directory", ErrInvalidConfig)
	}
	if err := os.MkdirAll(cfg.Dir, 0o700); err != nil {
		return nil, err
	}
	store, err := openSealedStateStore(cfg.Dir, cfg.StateKey)
	if err != nil {
		return nil, err
	}
	n := &Node{
		server: &tsnet.Server{
			Dir:        cfg.Dir,
			Hostname:   cfg.Hostname,
			Store:      store,
			ControlURL: cmp.Or(cfg.ControlURL, ipn.DefaultControlURL),
			Logf:       logger.Discard,
			UserLogf:   logger.Discard,
		},
		pings: map[tailcfg.StableNodeID]PingResult{},
	}
	n.readStatus = func(ctx context.Context) (*ipnstate.Status, error) {
		lc, err := n.localClient()
		if err != nil {
			return nil, err
		}
		return lc.Status(ctx)
	}
	n.dialTailnet = func(ctx context.Context, network, address string) (net.Conn, error) {
		if _, err := n.localClient(); err != nil {
			return nil, err
		}
		return n.server.Dial(ctx, network, address)
	}
	return n, nil
}

// Start connects the node to its tailnet and returns without waiting for it to run.
func (n *Node) Start() error {
	n.mu.Lock()
	defer n.mu.Unlock()
	switch {
	case n.closed:
		return ErrClosed
	case n.client != nil:
		return nil
	}
	if err := prepareNodeEnvironment(); err != nil {
		return err
	}
	if err := n.server.Start(); err != nil {
		return err
	}
	lc, err := n.server.LocalClient()
	if err != nil {
		return err
	}
	n.client = lc
	return nil
}

// A setenv from Swift after the Go runtime loads never reaches os.Getenv in
// tsnet, so the node sets its knobs from Go before each start.
func prepareNodeEnvironment() error {
	for _, feature := range plaintextDiskFeatures {
		if feature.linked {
			return fmt.Errorf("%w: the build has no %s tag", ErrPlaintextFeatureLinked, feature.omitTag)
		}
	}
	envknob.SetNoLogsNoSupport()
	for _, name := range []string{"TS_AUTHKEY", "TS_AUTH_KEY", "TS_CLIENT_SECRET", "TS_CLIENT_ID", "TS_ID_TOKEN", "TS_AUDIENCE"} {
		if err := os.Unsetenv(name); err != nil {
			return err
		}
	}
	return nil
}

func (n *Node) localClient() (*local.Client, error) {
	n.mu.Lock()
	defer n.mu.Unlock()
	switch {
	case n.closed:
		return nil, ErrClosed
	case n.client == nil:
		return nil, ErrNotStarted
	}
	return n.client, nil
}

func (n *Node) Status(ctx context.Context) (Status, error) {
	st, err := n.readStatus(ctx)
	if err != nil {
		return Status{}, err
	}
	n.mu.Lock()
	pings := maps.Clone(n.pings)
	n.mu.Unlock()
	return statusFromIPN(st, pings), nil
}

func (n *Node) BeginInteractiveLogin(ctx context.Context) error {
	lc, err := n.localClient()
	if err != nil {
		return err
	}
	return lc.StartLoginInteractive(ctx)
}

func (n *Node) Logout(ctx context.Context) error {
	lc, err := n.localClient()
	if err != nil {
		return err
	}
	return lc.Logout(ctx)
}

func (n *Node) Whois(ctx context.Context, remoteAddress string) (Whois, error) {
	lc, err := n.localClient()
	if err != nil {
		return Whois{}, err
	}
	res, err := lc.WhoIs(ctx, remoteAddress)
	switch {
	case errors.Is(err, local.ErrPeerNotFound):
		return Whois{}, fmt.Errorf("%w: %s", ErrPeerNotFound, remoteAddress)
	case err != nil:
		return Whois{}, err
	}
	return whoisFromAPI(res)
}

// Ping sends one disco ping to the peer and keeps the result for the next Status.
func (n *Node) Ping(ctx context.Context, id tailcfg.StableNodeID) (PingResult, error) {
	lc, err := n.localClient()
	if err != nil {
		return PingResult{}, err
	}
	addr, err := n.peerAddress(ctx, id)
	if err != nil {
		return PingResult{}, err
	}
	pingCtx, cancel := context.WithTimeout(ctx, pingTimeout)
	defer cancel()
	res, err := lc.Ping(pingCtx, addr, tailcfg.PingDisco)
	var result PingResult
	switch {
	case errors.Is(pingCtx.Err(), context.DeadlineExceeded):
		result = PingResult{Kind: PingTimedOut}
	case err != nil:
		return PingResult{}, err
	case res.Err != "":
		return PingResult{}, fmt.Errorf("node: ping %s: %s", id, res.Err)
	default:
		result = PingResult{Kind: PingReply, LatencySeconds: res.LatencySeconds}
	}
	n.mu.Lock()
	n.pings[id] = result
	n.mu.Unlock()
	return result, nil
}

// StartRelay copies datagrams between tailnetPort on each tailnet address and 127.0.0.1:loopbackPort.
func (n *Node) StartRelay(tailnetPort, loopbackPort uint16) error {
	n.mu.Lock()
	defer n.mu.Unlock()
	switch {
	case n.closed:
		return ErrClosed
	case n.client == nil:
		return ErrNotStarted
	case n.relay != nil:
		return ErrRelayRunning
	}
	var listeners []net.PacketConn
	ip4, ip6 := n.server.TailscaleIPs()
	for _, ip := range []netip.Addr{ip4, ip6} {
		if !ip.IsValid() {
			continue
		}
		pc, err := n.server.ListenPacket("udp", netip.AddrPortFrom(ip, tailnetPort).String())
		if err != nil {
			for _, l := range listeners {
				l.Close()
			}
			return err
		}
		listeners = append(listeners, pc)
	}
	if len(listeners) == 0 {
		return ErrNoTailnetAddress
	}
	n.relay = relay.Start(relay.Config{
		Listeners:        listeners,
		LoopbackPort:     loopbackPort,
		IdleTimeout:      relayIdleTimeout,
		DeniedCloseDelay: relayDeniedCloseDelay,
		MaxFlows:         relayMaxFlows,
		MaxFlowsPerNode:  relayMaxFlowsPerNode,
		NodeOf:           n.peerNodeOf,
	})
	return nil
}

func (n *Node) peerNodeOf(addr netip.Addr) (string, bool) {
	ctx, cancel := context.WithTimeout(context.Background(), relayNodeWhoisTimeout)
	defer cancel()
	who, err := n.Whois(ctx, addr.String())
	if err != nil || who.Node.StableID == "" {
		return "", false
	}
	return who.Node.StableID, true
}

// CloseRelayFlow closes the relay flow of peer that sends from loopbackPort at relayDeniedCloseDelay after the call,
// so the Host denial reply still reaches the peer. Traffic does not delay the close. Each other flow stays open,
// also a flow of another peer that now sends from loopbackPort.
func (n *Node) CloseRelayFlow(loopbackPort uint16, peer netip.AddrPort) {
	n.mu.Lock()
	r := n.relay
	n.mu.Unlock()
	if r != nil {
		r.CloseFlow(loopbackPort, peer)
	}
}

// RelaySource returns the tailnet peer whose relay flow sends from the given loopback port.
func (n *Node) RelaySource(loopbackPort uint16) (netip.AddrPort, bool) {
	n.mu.Lock()
	r := n.relay
	n.mu.Unlock()
	if r == nil {
		return netip.AddrPort{}, false
	}
	return r.PeerForLoopbackPort(loopbackPort)
}

func (n *Node) CloseRelays() error {
	n.mu.Lock()
	r := n.relay
	n.relay = nil
	n.mu.Unlock()
	if r == nil {
		return nil
	}
	return r.Close()
}

// OpenPacketPath returns a loopback UDP port that carries datagrams to the
// peer on HostRelayPort. It finds the peer address from a new status read.
func (n *Node) OpenPacketPath(ctx context.Context, id tailcfg.StableNodeID) (uint16, error) {
	addr, err := n.peerAddress(ctx, id)
	if err != nil {
		return 0, err
	}
	tailnet, err := n.dialTailnet(ctx, "udp", netip.AddrPortFrom(addr, HostRelayPort).String())
	if err != nil {
		return 0, err
	}
	path, err := openPacketPath(tailnet)
	if err != nil {
		tailnet.Close()
		return 0, err
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.closed {
		path.close()
		return 0, ErrClosed
	}
	n.paths = append(n.paths, path)
	return path.port, nil
}

// ClosePacketPath closes the packet path on loopbackPort. A port with no path is a no-op.
func (n *Node) ClosePacketPath(loopbackPort uint16) {
	n.mu.Lock()
	i := slices.IndexFunc(n.paths, func(p *packetPath) bool { return p.port == loopbackPort })
	if i < 0 {
		n.mu.Unlock()
		return
	}
	path := n.paths[i]
	n.paths = slices.Delete(n.paths, i, i+1)
	n.mu.Unlock()
	path.close()
}

func (n *Node) peerAddress(ctx context.Context, id tailcfg.StableNodeID) (netip.Addr, error) {
	st, err := n.readStatus(ctx)
	if err != nil {
		return netip.Addr{}, err
	}
	for _, peer := range st.Peer {
		if peer.ID == id && len(peer.TailscaleIPs) > 0 {
			return peer.TailscaleIPs[0], nil
		}
	}
	return netip.Addr{}, fmt.Errorf("%w: %s", ErrPeerNotFound, id)
}

func (n *Node) closePacketPaths() {
	n.mu.Lock()
	paths := n.paths
	n.paths = nil
	n.mu.Unlock()
	for _, p := range paths {
		p.close()
	}
}

// Close stops each relay, packet path and node socket. The sign-in stays in the state file.
func (n *Node) Close() error {
	n.mu.Lock()
	started := n.client != nil && !n.closed
	n.closed = true
	n.mu.Unlock()
	relayErr := n.CloseRelays()
	n.closePacketPaths()
	if !started {
		return relayErr
	}
	return errors.Join(relayErr, n.server.Close())
}
