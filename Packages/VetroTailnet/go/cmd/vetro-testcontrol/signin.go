package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"

	"tailscale.com/tailcfg"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/key"
	"tailscale.com/util/rands"
)

const signInPathPrefix = "/a/"

type signInGate struct {
	control *testcontrol.Server

	mu       sync.Mutex
	pending  map[string]pendingSignIn
	signedIn map[key.NodePublic]bool
}

type pendingSignIn struct {
	nodeKey key.NodePublic
	done    chan struct{}
}

func newSignInGate(control *testcontrol.Server) *signInGate {
	return &signInGate{
		control:  control,
		pending:  map[string]pendingSignIn{},
		signedIn: map[key.NodePublic]bool{},
	}
}

// testcontrol has no hook on the register reply, so the gate answers a node key
// that waits on sign-in from MaybeRejectRequest with status 200.
func (g *signInGate) screenRegister(r *http.Request) (status int, retryAfter, msg string) {
	var req tailcfg.RegisterRequest
	if err := readJSONBody(r, &req); err != nil {
		return http.StatusBadRequest, "", err.Error()
	}
	if done, ok := g.pendingSignInDone(req.Followup); ok {
		select {
		case <-done:
		case <-r.Context().Done():
			return http.StatusServiceUnavailable, "", "the sign-in wait ended"
		}
	}
	if signInURL, waits := g.signInURL(req.NodeKey); waits {
		reply, err := json.Marshal(tailcfg.RegisterResponse{AuthURL: signInURL})
		if err != nil {
			return http.StatusInternalServerError, "", err.Error()
		}
		return http.StatusOK, "", string(reply)
	}
	// testcontrol waits forever on a Followup path that it did not issue.
	req.Followup = ""
	if err := setJSONBody(r, req); err != nil {
		return http.StatusInternalServerError, "", err.Error()
	}
	return 0, "", ""
}

func (g *signInGate) pendingSignInDone(followup string) (<-chan struct{}, bool) {
	followupURL, err := url.Parse(followup)
	if err != nil {
		return nil, false
	}
	code, ok := strings.CutPrefix(followupURL.Path, signInPathPrefix)
	if !ok {
		return nil, false
	}
	g.mu.Lock()
	defer g.mu.Unlock()
	signIn, ok := g.pending[code]
	return signIn.done, ok
}

func (g *signInGate) signInURL(nodeKey key.NodePublic) (string, bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.signedIn[nodeKey] {
		return "", false
	}
	code := rands.HexString(24)
	g.pending[code] = pendingSignIn{nodeKey: nodeKey, done: make(chan struct{})}
	return g.control.BaseURL() + signInPathPrefix + code, true
}

func (g *signInGate) serveSignIn(w http.ResponseWriter, r *http.Request) {
	code := r.PathValue("code")
	g.mu.Lock()
	signIn, ok := g.pending[code]
	if ok {
		delete(g.pending, code)
		g.signedIn[signIn.nodeKey] = true
		close(signIn.done)
	}
	g.mu.Unlock()
	if !ok {
		http.NotFound(w, r)
	}
}

func renameToHostname(control *testcontrol.Server, r *http.Request) (status int, retryAfter, msg string) {
	var req tailcfg.MapRequest
	if err := readJSONBody(r, &req); err != nil {
		return http.StatusBadRequest, "", err.Error()
	}
	if req.Stream || req.Hostinfo == nil {
		return 0, "", ""
	}
	name := req.Hostinfo.Hostname + "." + magicDNSDomain + "."
	node := control.Node(req.NodeKey)
	if node == nil || node.Name == name {
		return 0, "", ""
	}
	node.Name = name
	control.UpdateNode(node)
	return 0, "", ""
}

func readJSONBody(r *http.Request, v any) error {
	body, err := io.ReadAll(r.Body)
	r.Body.Close()
	if err != nil {
		return err
	}
	r.Body = io.NopCloser(bytes.NewReader(body))
	return json.Unmarshal(body, v)
}

func setJSONBody(r *http.Request, v any) error {
	body, err := json.Marshal(v)
	if err != nil {
		return err
	}
	r.Body = io.NopCloser(bytes.NewReader(body))
	return nil
}
