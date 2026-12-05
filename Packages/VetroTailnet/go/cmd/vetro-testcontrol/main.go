package main

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"time"

	"tailscale.com/derp/derpserver"
	"tailscale.com/net/stunserver"
	"tailscale.com/tailcfg"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/key"
	"tailscale.com/types/logger"
)

const (
	loopback       = "127.0.0.1"
	magicDNSDomain = "tail-scale.ts.net"
)

func main() {
	keyExpiryHost := flag.String("key-expiry-host", "", "host name of the node that gets -key-expiry")
	keyExpiry := flag.String("key-expiry", "", "RFC 3339 node key expiry for -key-expiry-host")
	requireAuth := flag.Bool("require-auth", false, "hold each new node key on NeedsLogin until a request to its /a/<code> sign-in URL")
	flag.Parse()
	log.SetOutput(io.Discard)
	if err := run(*keyExpiryHost, *keyExpiry, *requireAuth); err != nil {
		fmt.Fprintln(os.Stderr, "vetro-testcontrol:", err)
		os.Exit(1)
	}
}

func run(keyExpiryHost, keyExpiry string, requireAuth bool) error {
	derpMap, err := startDERPAndSTUN()
	if err != nil {
		return err
	}
	control := &testcontrol.Server{
		DERPMap:        derpMap,
		DNSConfig:      &tailcfg.DNSConfig{Proxied: true},
		MagicDNSDomain: magicDNSDomain,
		AllOnline:      true,
		Logf:           logger.Discard,
	}
	if keyExpiryHost != "" {
		expiry, err := time.Parse(time.RFC3339, keyExpiry)
		if err != nil {
			return fmt.Errorf("-key-expiry: %w", err)
		}
		control.SetOnMapRequest(func(nodeKey key.NodePublic) {
			go setKeyExpiry(control, nodeKey, keyExpiryHost, expiry)
		})
	}
	mux := http.NewServeMux()
	mux.Handle("/", control)
	screenRegister := func(*http.Request) (int, string, string) { return 0, "", "" }
	if requireAuth {
		gate := newSignInGate(control)
		mux.HandleFunc(signInPathPrefix+"{code}", gate.serveSignIn)
		screenRegister = gate.screenRegister
	}
	control.MaybeRejectRequest = func(r *http.Request) (int, string, string) {
		switch r.URL.Path {
		case "/machine/map":
			return renameToHostname(control, r)
		case "/machine/register":
			return screenRegister(r)
		}
		return 0, "", ""
	}
	control.HTTPTestServer = httptest.NewUnstartedServer(mux)
	control.HTTPTestServer.Start()

	if err := json.NewEncoder(os.Stdout).Encode(struct {
		ControlURL string `json:"controlURL"`
	}{control.BaseURL()}); err != nil {
		return err
	}
	_, err = io.Copy(io.Discard, os.Stdin)
	return err
}

// testcontrol calls the map request hook while it holds its lock, so the
// update runs on its own goroutine.
func setKeyExpiry(control *testcontrol.Server, nodeKey key.NodePublic, host string, expiry time.Time) {
	node := control.Node(nodeKey)
	if node == nil || node.Hostinfo.Hostname() != host || node.KeyExpiry.Equal(expiry) {
		return
	}
	node.KeyExpiry = expiry
	control.UpdateNode(node)
}

func startDERPAndSTUN() (*tailcfg.DERPMap, error) {
	derpListener, err := net.Listen("tcp", net.JoinHostPort(loopback, "0"))
	if err != nil {
		return nil, err
	}
	derp := derpserver.New(key.NewNode(), logger.Discard)
	derpHTTP := httptest.NewUnstartedServer(derpserver.Handler(derp))
	derpHTTP.Listener.Close()
	derpHTTP.Listener = derpListener
	derpHTTP.Config.ErrorLog = log.New(io.Discard, "", 0)
	derpHTTP.Config.TLSNextProto = map[string]func(*http.Server, *tls.Conn, http.Handler){}
	derpHTTP.StartTLS()

	stun := stunserver.New(context.Background())
	if err := stun.Listen(net.JoinHostPort(loopback, "0")); err != nil {
		return nil, err
	}
	go stun.Serve()

	return &tailcfg.DERPMap{Regions: map[tailcfg.DERPRegionID]*tailcfg.DERPRegion{
		1: {
			RegionID:   1,
			RegionCode: "test",
			Nodes: []*tailcfg.DERPNode{{
				Name:             "t1",
				RegionID:         1,
				HostName:         loopback,
				IPv4:             loopback,
				IPv6:             "none",
				STUNPort:         stun.LocalAddr().(*net.UDPAddr).Port,
				DERPPort:         derpListener.Addr().(*net.TCPAddr).Port,
				InsecureForTests: true,
				STUNTestIP:       loopback,
			}},
		},
	}}, nil
}
