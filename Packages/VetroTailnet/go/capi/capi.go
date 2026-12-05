package main

// #include <stdint.h>
// #include <stdlib.h>
import "C"

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"runtime/debug"
	"sync"
	"time"
	"unsafe"

	"tailscale.com/tailcfg"

	"github.com/comonadhq/vetro/tailnet/node"
)

const (
	tailscaleModule = "tailscale.com"
	callTimeout     = 15 * time.Second
)

var errUnknownHandle = errors.New("capi: no node has this handle")

type nodeRegistry struct {
	mu    sync.Mutex
	last  int64
	nodes map[int64]*node.Node
}

var nodes = nodeRegistry{nodes: map[int64]*node.Node{}}

func (r *nodeRegistry) add(n *node.Node) int64 {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.last++
	r.nodes[r.last] = n
	return r.last
}

func (r *nodeRegistry) get(handle int64) (*node.Node, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	n, ok := r.nodes[handle]
	if !ok {
		return nil, fmt.Errorf("%w: %d", errUnknownHandle, handle)
	}
	return n, nil
}

func (r *nodeRegistry) remove(handle int64) (*node.Node, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	n, ok := r.nodes[handle]
	if !ok {
		return nil, fmt.Errorf("%w: %d", errUnknownHandle, handle)
	}
	delete(r.nodes, handle)
	return n, nil
}

type configJSON struct {
	Hostname   string `json:"hostname"`
	Dir        string `json:"dir"`
	StateKey   []byte `json:"stateKey"`
	ControlURL string `json:"controlURL"`
}

func parseConfig(raw string) (node.Config, error) {
	decoder := json.NewDecoder(bytes.NewReader([]byte(raw)))
	decoder.DisallowUnknownFields()
	var parsed configJSON
	if err := decoder.Decode(&parsed); err != nil {
		return node.Config{}, fmt.Errorf("%w: %v", node.ErrInvalidConfig, err)
	}
	var key [32]byte
	if len(parsed.StateKey) != len(key) {
		return node.Config{}, fmt.Errorf("%w: the state key has %d bytes; want %d", node.ErrInvalidConfig, len(parsed.StateKey), len(key))
	}
	copy(key[:], parsed.StateKey)
	return node.Config{Hostname: parsed.Hostname, Dir: parsed.Dir, StateKey: key, ControlURL: parsed.ControlURL}, nil
}

func newNode(rawConfig string) (int64, error) {
	cfg, err := parseConfig(rawConfig)
	if err != nil {
		return 0, err
	}
	n, err := node.New(cfg)
	if err != nil {
		return 0, err
	}
	return nodes.add(n), nil
}

func startNode(handle int64) error {
	n, err := nodes.get(handle)
	if err != nil {
		return err
	}
	return n.Start()
}

func nodeStatus(handle int64) (string, error) {
	n, err := nodes.get(handle)
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	st, err := n.Status(ctx)
	if err != nil {
		return "", err
	}
	return marshal(st)
}

func beginLogin(handle int64) error {
	n, err := nodes.get(handle)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	return n.BeginInteractiveLogin(ctx)
}

func whois(handle int64, remoteAddress string) (string, error) {
	n, err := nodes.get(handle)
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	who, err := n.Whois(ctx, remoteAddress)
	if err != nil {
		return "", err
	}
	return marshal(who)
}

func ping(handle int64, stableNodeID string) (string, error) {
	n, err := nodes.get(handle)
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	result, err := n.Ping(ctx, tailcfg.StableNodeID(stableNodeID))
	if err != nil {
		return "", err
	}
	return marshal(result)
}

func logout(handle int64) error {
	n, err := nodes.get(handle)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	return n.Logout(ctx)
}

func closeNode(handle int64) error {
	n, err := nodes.remove(handle)
	if err != nil {
		return err
	}
	return n.Close()
}

func startRelay(handle int64, tailnetPort, loopbackPort uint16) error {
	n, err := nodes.get(handle)
	if err != nil {
		return err
	}
	return n.StartRelay(tailnetPort, loopbackPort)
}

func relaySource(handle int64, loopbackPort uint16) (string, bool, error) {
	n, err := nodes.get(handle)
	if err != nil {
		return "", false, err
	}
	source, ok := n.RelaySource(loopbackPort)
	if !ok {
		return "", false, nil
	}
	return source.String(), true, nil
}

func closeFlow(handle int64, loopbackPort uint16, peerAddress string, peerPort uint16) error {
	n, err := nodes.get(handle)
	if err != nil {
		return err
	}
	addr, err := netip.ParseAddr(peerAddress)
	if err != nil {
		return fmt.Errorf("capi: the relay flow peer: %w", err)
	}
	n.CloseRelayFlow(loopbackPort, netip.AddrPortFrom(addr, peerPort))
	return nil
}

func closeRelays(handle int64) error {
	n, err := nodes.get(handle)
	if err != nil {
		return err
	}
	return n.CloseRelays()
}

func openPacketPath(handle int64, stableNodeID string) (uint16, error) {
	n, err := nodes.get(handle)
	if err != nil {
		return 0, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), callTimeout)
	defer cancel()
	return n.OpenPacketPath(ctx, tailcfg.StableNodeID(stableNodeID))
}

func closePacketPath(handle int64, loopbackPort uint16) error {
	n, err := nodes.get(handle)
	if err != nil {
		return err
	}
	n.ClosePacketPath(loopbackPort)
	return nil
}

func marshal(v any) (string, error) {
	b, err := json.Marshal(v)
	return string(b), err
}

func errorCode(err error) string {
	switch {
	case errors.Is(err, errUnknownHandle):
		return "unknownHandle"
	case errors.Is(err, node.ErrInvalidConfig):
		return "invalidConfig"
	case errors.Is(err, node.ErrNotStarted), errors.Is(err, node.ErrClosed):
		return "notStarted"
	case errors.Is(err, node.ErrPeerNotFound):
		return "peerNotFound"
	case errors.Is(err, node.ErrStateUnreadable):
		return "stateUnreadable"
	case errors.Is(err, node.ErrRelayRunning), errors.Is(err, node.ErrNoTailnetAddress):
		return "relayFailed"
	default:
		return "failed"
	}
}

func errorJSON(err error) string {
	b, marshalErr := json.Marshal(struct {
		Code    string `json:"code"`
		Message string `json:"message"`
	}{errorCode(err), err.Error()})
	if marshalErr != nil {
		return `{"code":"failed","message":"capi: the error does not encode as JSON"}`
	}
	return string(b)
}

func cError(err error) *C.char {
	if err == nil {
		return nil
	}
	return C.CString(errorJSON(err))
}

//export VetroTailnetNew
func VetroTailnetNew(configJSON *C.char, handle *C.int64_t) *C.char {
	h, err := newNode(C.GoString(configJSON))
	if err == nil {
		*handle = C.int64_t(h)
	}
	return cError(err)
}

//export VetroTailnetStart
func VetroTailnetStart(handle C.int64_t) *C.char {
	return cError(startNode(int64(handle)))
}

//export VetroTailnetStatus
func VetroTailnetStatus(handle C.int64_t, statusJSON **C.char) *C.char {
	st, err := nodeStatus(int64(handle))
	if err == nil {
		*statusJSON = C.CString(st)
	}
	return cError(err)
}

//export VetroTailnetBeginLogin
func VetroTailnetBeginLogin(handle C.int64_t) *C.char {
	return cError(beginLogin(int64(handle)))
}

//export VetroTailnetWhois
func VetroTailnetWhois(handle C.int64_t, remoteAddress *C.char, whoisJSON **C.char) *C.char {
	who, err := whois(int64(handle), C.GoString(remoteAddress))
	if err == nil {
		*whoisJSON = C.CString(who)
	}
	return cError(err)
}

//export VetroTailnetPing
func VetroTailnetPing(handle C.int64_t, stableNodeID *C.char, pingJSON **C.char) *C.char {
	result, err := ping(int64(handle), C.GoString(stableNodeID))
	if err == nil {
		*pingJSON = C.CString(result)
	}
	return cError(err)
}

//export VetroTailnetLogout
func VetroTailnetLogout(handle C.int64_t) *C.char {
	return cError(logout(int64(handle)))
}

//export VetroTailnetClose
func VetroTailnetClose(handle C.int64_t) *C.char {
	return cError(closeNode(int64(handle)))
}

//export VetroTailnetStartRelay
func VetroTailnetStartRelay(handle C.int64_t, tailnetPort, loopbackPort C.uint16_t) *C.char {
	return cError(startRelay(int64(handle), uint16(tailnetPort), uint16(loopbackPort)))
}

//export VetroTailnetRelaySource
func VetroTailnetRelaySource(handle C.int64_t, loopbackPort C.uint16_t, source **C.char) *C.char {
	address, ok, err := relaySource(int64(handle), uint16(loopbackPort))
	if err != nil {
		return cError(err)
	}
	*source = nil
	if ok {
		*source = C.CString(address)
	}
	return nil
}

//export VetroTailnetCloseFlow
func VetroTailnetCloseFlow(handle C.int64_t, loopbackPort C.uint16_t, peerAddress *C.char, peerPort C.uint16_t) *C.char {
	return cError(closeFlow(int64(handle), uint16(loopbackPort), C.GoString(peerAddress), uint16(peerPort)))
}

//export VetroTailnetCloseRelays
func VetroTailnetCloseRelays(handle C.int64_t) *C.char {
	return cError(closeRelays(int64(handle)))
}

//export VetroTailnetOpenPacketPath
func VetroTailnetOpenPacketPath(handle C.int64_t, stableNodeID *C.char, loopbackPort *C.uint16_t) *C.char {
	port, err := openPacketPath(int64(handle), C.GoString(stableNodeID))
	if err == nil {
		*loopbackPort = C.uint16_t(port)
	}
	return cError(err)
}

//export VetroTailnetClosePacketPath
func VetroTailnetClosePacketPath(handle C.int64_t, loopbackPort C.uint16_t) *C.char {
	return cError(closePacketPath(int64(handle), uint16(loopbackPort)))
}

func linkedTailnetVersion() string {
	version := "unknown"
	if info, ok := debug.ReadBuildInfo(); ok {
		for _, dep := range info.Deps {
			if dep.Path == tailscaleModule {
				version = dep.Version
			}
		}
	}
	return tailscaleModule + "@" + version
}

//export VetroTailnetVersion
func VetroTailnetVersion() *C.char {
	return C.CString(linkedTailnetVersion())
}

//export VetroTailnetFreeString
func VetroTailnetFreeString(s *C.char) {
	C.free(unsafe.Pointer(s))
}

func main() {}
