package node

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"io/fs"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"tailscale.com/logtail"
	"tailscale.com/tailcfg"
	"tailscale.com/tailcfg/nodecap"
	"tailscale.com/tka"
	"tailscale.com/tstest/integration/testcontrol"
)

const logNodeRunLimit = 2 * time.Minute

var tailnetAddressText = regexp.MustCompile(`100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}|fd7a:115c:a1e0:`)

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

func productionBuildTags(t *testing.T) string {
	t.Helper()
	tags, err := os.ReadFile(filepath.Join("..", "build-tags"))
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimSpace(string(tags))
}

func buildLogNode(t *testing.T, tags string) string {
	t.Helper()
	bin := filepath.Join(t.TempDir(), "lognode")
	if out, err := exec.Command("go", "build", "-tags", tags, "-o", bin, "./testdata/lognode").CombinedOutput(); err != nil {
		t.Fatalf("build the log node with tags %q: %v\n%s", tags, err, out)
	}
	return bin
}

func logNodeEnvironment(proxyURL string) []string {
	var env []string
	for _, entry := range os.Environ() {
		name, _, _ := strings.Cut(entry, "=")
		switch strings.ToUpper(name) {
		case "TS_NO_LOGS_NO_SUPPORT", "TS_LOG_TARGET", "TS_DEBUG_LOGTAIL_FLUSHDELAY", "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY":
			continue
		}
		env = append(env, entry)
	}
	return append(env, "HTTPS_PROXY="+proxyURL, "HTTP_PROXY="+proxyURL)
}

func runLogNode(t *testing.T, bin, mode, controlURL, proxyURL string) {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), logNodeRunLimit)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, "-mode", mode, "-control", controlURL, "-dir", filepath.Join(t.TempDir(), mode))
	cmd.Env = append(logNodeEnvironment(proxyURL), "TS_DEBUG_LOGTAIL_FLUSHDELAY=0s")
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("log node in mode %s: %v\n%s", mode, err, out)
	}
}

func logServiceRequests(t *testing.T, bin, mode string, control *testcontrol.Server, proxyURL string, proxy *proxyRecorder) []string {
	t.Helper()
	runLogNode(t, bin, mode, control.BaseURL(), proxyURL)
	requests := proxy.take()
	t.Logf("a %s node sent %d requests through the proxy: %q", mode, len(requests), requests)
	return slices.DeleteFunc(requests, func(r string) bool { return !strings.Contains(r, logtail.DefaultHost) })
}

func TestNodeSendsNoRequestToTheLogService(t *testing.T) {
	control := startControl(t, nil)
	proxy := &proxyRecorder{}
	proxyServer := httptest.NewServer(proxy)
	t.Cleanup(proxyServer.Close)

	vetro := buildLogNode(t, productionBuildTags(t))
	if requests := logServiceRequests(t, vetro, "vetro", control, proxyServer.URL, proxy); len(requests) != 0 {
		t.Errorf("a Vetro node sent %q to the log service; want 0 requests", requests)
	}
	stock := buildLogNode(t, "")
	if requests := logServiceRequests(t, stock, "stock", control, proxyServer.URL, proxy); len(requests) == 0 {
		t.Errorf("positive control: a stock tsnet node sent no request to %s through the proxy", logtail.DefaultHost)
	}
}

func TestNodeTellsTheControlPlaneItSendsNoLogs(t *testing.T) {
	control := startControl(t, nil)
	proxyServer := httptest.NewServer(&proxyRecorder{})
	t.Cleanup(proxyServer.Close)

	bin := buildLogNode(t, productionBuildTags(t))
	runLogNode(t, bin, "vetro", control.BaseURL(), proxyServer.URL)
	runLogNode(t, bin, "stock", control.BaseURL(), proxyServer.URL)

	got := map[string]bool{}
	for _, n := range control.AllNodes() {
		got[n.Hostinfo.Hostname()] = n.Hostinfo.NoLogsNoSupport()
	}
	if want := map[string]bool{"lognode-vetro": true, "lognode-stock": false}; !maps.Equal(got, want) {
		t.Errorf("the control plane saw the no-logs flags %v; want %v, with the stock node as the positive control", got, want)
	}
}

type stateDirectoryScan struct {
	files     []string
	plaintext []string
}

func scanStateDirectory(t *testing.T, dir string, nodeNames ...string) stateDirectoryScan {
	t.Helper()
	var scan stateDirectoryScan
	err := filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		rel, err := filepath.Rel(dir, path)
		if err != nil {
			return err
		}
		scan.files = append(scan.files, rel)
		content, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		for _, name := range nodeNames {
			if bytes.Contains(content, []byte(name)) {
				scan.plaintext = append(scan.plaintext, rel+" holds the node name "+name)
			}
		}
		if address := tailnetAddressText.Find(content); address != nil {
			scan.plaintext = append(scan.plaintext, rel+" holds the tailnet address "+string(address))
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return scan
}

func scanWithPeerAndAfterExit(t *testing.T, bin, mode, controlURL string, nodeNames ...string) (withPeer, exited stateDirectoryScan) {
	t.Helper()
	proxyServer := httptest.NewServer(&proxyRecorder{})
	defer proxyServer.Close()
	dir := filepath.Join(t.TempDir(), mode)
	ctx, cancel := context.WithTimeout(t.Context(), logNodeRunLimit)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, "-mode", mode, "-control", controlURL, "-dir", dir, "-peers", "1")
	cmd.Env = logNodeEnvironment(proxyServer.URL)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	stdin, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	if line, err := bufio.NewReader(stdout).ReadString('\n'); line != "running\n" {
		stdin.Close()
		t.Fatalf("log node in mode %s printed %q, %v; want running\nwait: %v\n%s", mode, line, err, cmd.Wait(), stderr.Bytes())
	}
	withPeer = scanStateDirectory(t, dir, nodeNames...)
	stdin.Close()
	if err := cmd.Wait(); err != nil {
		t.Fatalf("log node in mode %s: %v\n%s", mode, err, stderr.Bytes())
	}
	return withPeer, scanStateDirectory(t, dir, nodeNames...)
}

func lockTailnet(t *testing.T, signer *Node) {
	t.Helper()
	awaitRunning(t, signer)
	lc, err := signer.localClient()
	if err != nil {
		t.Fatal(err)
	}
	st, err := lc.TailnetLockStatus(t.Context())
	if err != nil {
		t.Fatal(err)
	}
	var disablementSecret [32]byte
	rand.Read(disablementSecret[:])
	signingKey := tka.Key{Kind: tka.Key25519, Public: st.PublicKey.Verifier(), Votes: 1}
	if _, err := lc.TailnetLockInit(t.Context(), []tka.Key{signingKey}, [][]byte{tka.DisablementKDF(disablementSecret[:])}, nil); err != nil {
		t.Fatalf("lock the tailnet: %v", err)
	}
}

const tailnetLockDir = "tka-profiles"

func isTailnetLockFile(rel string) bool {
	return strings.HasPrefix(rel, tailnetLockDir+string(filepath.Separator))
}

func TestNodeStateDirectoryHoldsOnlyTheSealedStateFileAndPublicTailnetLockData(t *testing.T) {
	const peerName = "statedir-peer-vetro"
	control := startControl(t, func(c *testcontrol.Server) {
		c.DefaultNodeCapabilities = &tailcfg.NodeCapMap{tailcfg.NodeAttrCacheNetworkMaps: nil, nodecap.TailnetLock: nil}
	})
	lockTailnet(t, startNode(t, control, peerName))

	bin := buildLogNode(t, productionBuildTags(t))
	withPeer, exited := scanWithPeerAndAfterExit(t, bin, "vetro", control.BaseURL(), "lognode-vetro", peerName)
	for phase, scan := range map[string]stateDirectoryScan{"with a peer in the netmap": withPeer, "after the node exits": exited} {
		otherFiles := slices.DeleteFunc(slices.Clone(scan.files), isTailnetLockFile)
		if !slices.Equal(otherFiles, []string{stateFileName}) || len(scan.plaintext) != 0 {
			t.Errorf("%s, the state directory holds %q with plaintext %q; want only %s and files under %s/, with none", phase, scan.files, scan.plaintext, stateFileName, tailnetLockDir)
		}
		if len(otherFiles) == len(scan.files) {
			t.Errorf("%s, the state directory holds %q; want Tailnet Lock files under %s/ for the scan to read", phase, scan.files, tailnetLockDir)
		}
	}

	stock, _ := scanWithPeerAndAfterExit(t, buildLogNode(t, ""), "stock", control.BaseURL(), "lognode-stock", peerName)
	if !slices.ContainsFunc(stock.plaintext, func(hit string) bool { return strings.HasSuffix(hit, " holds the node name "+peerName) }) {
		t.Errorf("positive control: the state directory of a stock node with a peer holds %q with plaintext %q; want the peer name %s", stock.files, stock.plaintext, peerName)
	}
}
