package node

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"tailscale.com/logtail"
	"tailscale.com/tstest/integration/testcontrol"
)

const logNodeRunLimit = 2 * time.Minute

type proxyRecorder struct {
	mu       sync.Mutex
	requests []string
}

func (p *proxyRecorder) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	p.mu.Lock()
	p.requests = append(p.requests, r.Method+" "+r.Host)
	p.mu.Unlock()
	http.Error(w, "the test proxy refuses each request", http.StatusForbidden)
}

func (p *proxyRecorder) take() []string {
	p.mu.Lock()
	defer p.mu.Unlock()
	requests := p.requests
	p.requests = nil
	return requests
}

func buildLogNode(t *testing.T) string {
	t.Helper()
	bin := filepath.Join(t.TempDir(), "lognode")
	if out, err := exec.Command("go", "build", "-o", bin, "./testdata/lognode").CombinedOutput(); err != nil {
		t.Fatalf("build the log node: %v\n%s", err, out)
	}
	return bin
}

func logNodeEnvironment(proxyURL string) []string {
	var env []string
	for _, entry := range os.Environ() {
		name, _, _ := strings.Cut(entry, "=")
		switch strings.ToUpper(name) {
		case "TS_NO_LOGS_NO_SUPPORT", "TS_LOG_TARGET", "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY":
			continue
		}
		env = append(env, entry)
	}
	return append(env, "HTTPS_PROXY="+proxyURL, "HTTP_PROXY="+proxyURL, "TS_DEBUG_LOGTAIL_FLUSHDELAY=0s")
}

func logServiceRequests(t *testing.T, bin, mode string, control *testcontrol.Server, proxyURL string, proxy *proxyRecorder) []string {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), logNodeRunLimit)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, "-mode", mode, "-control", control.BaseURL(), "-dir", filepath.Join(t.TempDir(), mode))
	cmd.Env = logNodeEnvironment(proxyURL)
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("log node in mode %s: %v\n%s", mode, err, out)
	}
	requests := proxy.take()
	t.Logf("a %s node sent %d requests through the proxy: %q", mode, len(requests), requests)
	return slices.DeleteFunc(requests, func(r string) bool { return !strings.Contains(r, logtail.DefaultHost) })
}

func TestNodeSendsNoRequestToTheLogService(t *testing.T) {
	control := startControl(t, nil)
	proxy := &proxyRecorder{}
	proxyServer := httptest.NewServer(proxy)
	t.Cleanup(proxyServer.Close)
	bin := buildLogNode(t)

	if requests := logServiceRequests(t, bin, "vetro", control, proxyServer.URL, proxy); len(requests) != 0 {
		t.Errorf("a Vetro node sent %q to the log service; want 0 requests", requests)
	}
	if requests := logServiceRequests(t, bin, "stock", control, proxyServer.URL, proxy); len(requests) == 0 {
		t.Errorf("positive control: a stock tsnet node sent no request to %s through the proxy", logtail.DefaultHost)
	}
}
