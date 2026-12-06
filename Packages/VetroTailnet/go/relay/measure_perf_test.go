//go:build relayperf

package relay_test

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"math/rand/v2"
	"net"
	"net/netip"
	"os"
	"slices"
	"testing"
	"time"

	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
)

const (
	measureDurationEnv    = "VETRO_RELAY_MEASURE_DURATION"
	relayDelayEnv         = "VETRO_RELAY_PERF_DELAY"
	defaultMeasureRun     = 10 * time.Second
	offeredBitsPerSecond  = 12_000_000
	probeBytes            = 1200
	senderLossRate        = 0.01
	relayAddedP50Limit    = 3 * time.Millisecond
	relayLossLimitPercent = 3.0
	hostDirectEchoPort    = 47801
	drainAfterLastSend    = time.Second
	directPathWaitLimit   = 30 * time.Second
)

type pathSample struct {
	name           string
	attempted      int
	received       int
	rtts           []time.Duration
	run            time.Duration
	receivedBytes  int
	duplicateCount int
}

func (s pathSample) percentile(p float64) time.Duration {
	if len(s.rtts) == 0 {
		return 0
	}
	sorted := slices.Clone(s.rtts)
	slices.Sort(sorted)
	return sorted[int(p*float64(len(sorted)-1))]
}

func (s pathSample) lossPercent() float64 {
	if s.attempted == 0 {
		return 100
	}
	return 100 * float64(s.attempted-s.received) / float64(s.attempted)
}

func (s pathSample) throughputMbps() float64 {
	return float64(s.receivedBytes) * 8 / s.run.Seconds() / 1e6
}

func (s pathSample) String() string {
	return fmt.Sprintf("path=%-14s p50=%-10v p95=%-10v throughput=%.2fMbps loss=%.2f%% slots=%d echoed=%d duplicates=%d",
		s.name, s.percentile(0.50), s.percentile(0.95), s.throughputMbps(), s.lossPercent(), s.attempted, s.received, s.duplicateCount)
}

func durationFromEnv(t *testing.T, name string, unset time.Duration) time.Duration {
	t.Helper()
	raw := os.Getenv(name)
	if raw == "" {
		return unset
	}
	d, err := time.ParseDuration(raw)
	if err != nil || d <= 0 {
		t.Fatalf("%s=%q: want a positive Go duration", name, raw)
	}
	return d
}

type delayedListener struct {
	net.PacketConn
	delay time.Duration
}

func (l delayedListener) ReadFrom(p []byte) (int, net.Addr, error) {
	n, from, err := l.PacketConn.ReadFrom(p)
	if err == nil {
		time.Sleep(l.delay)
	}
	return n, from, err
}

func delayEachDatagram(listeners []net.PacketConn, delay time.Duration) []net.PacketConn {
	if delay == 0 {
		return listeners
	}
	delayed := make([]net.PacketConn, 0, len(listeners))
	for _, listener := range listeners {
		delayed = append(delayed, delayedListener{PacketConn: listener, delay: delay})
	}
	return delayed
}

func driveProbes(t *testing.T, name string, conn net.Conn, run time.Duration, runID uint64) pathSample {
	t.Helper()
	interval := time.Duration(int64(time.Second) * probeBytes * 8 / offeredBitsPerSecond)
	slots := int(run / interval)
	start := time.Now()

	type echo struct {
		seq uint64
		rtt time.Duration
	}
	echoes := make(chan echo, slots+1)
	readDone := make(chan error, 1)
	go func() {
		buf := make([]byte, 65535)
		for {
			n, err := conn.Read(buf)
			if err != nil {
				readDone <- err
				return
			}
			if n != probeBytes || binary.BigEndian.Uint64(buf[0:8]) != runID {
				continue
			}
			sentAt := time.Duration(binary.BigEndian.Uint64(buf[16:24]))
			echoes <- echo{seq: binary.BigEndian.Uint64(buf[8:16]), rtt: time.Since(start) - sentAt}
		}
	}()

	rng := rand.New(rand.NewPCG(runID, 20261204))
	probe := make([]byte, probeBytes)
	binary.BigEndian.PutUint64(probe[0:8], runID)
	sent := 0
	for slot := range slots {
		if wait := time.Duration(slot)*interval - time.Since(start); wait > 0 {
			time.Sleep(wait)
		}
		if rng.Float64() < senderLossRate {
			continue
		}
		binary.BigEndian.PutUint64(probe[8:16], uint64(slot))
		binary.BigEndian.PutUint64(probe[16:24], uint64(time.Since(start)))
		if _, err := conn.Write(probe); err != nil {
			t.Fatalf("%s: write probe %d: %v", name, slot, err)
		}
		sent++
	}
	if err := conn.SetReadDeadline(time.Now().Add(drainAfterLastSend)); err != nil {
		t.Fatalf("%s: set read deadline: %v", name, err)
	}
	var netErr net.Error
	if err := <-readDone; !errors.As(err, &netErr) || !netErr.Timeout() {
		t.Fatalf("%s: read echo: %v", name, err)
	}
	if err := conn.SetReadDeadline(time.Time{}); err != nil {
		t.Fatalf("%s: clear read deadline: %v", name, err)
	}
	close(echoes)

	sample := pathSample{name: name, attempted: slots, run: run}
	seen := make(map[uint64]bool, sent)
	for e := range echoes {
		if seen[e.seq] {
			sample.duplicateCount++
			continue
		}
		seen[e.seq] = true
		sample.received++
		sample.receivedBytes += probeBytes
		sample.rtts = append(sample.rtts, e.rtt)
	}
	return sample
}

func measurePath(t *testing.T, name string, conn net.Conn, run time.Duration, runID uint64) pathSample {
	t.Helper()
	driveProbes(t, name+" warmup", conn, min(time.Second, run/5), runID<<1)
	sample := driveProbes(t, name, conn, run, runID<<1|1)
	t.Log(sample)
	return sample
}

func serveEcho(t *testing.T, pc net.PacketConn) {
	t.Helper()
	done := make(chan struct{})
	go func() {
		defer close(done)
		buf := make([]byte, 65535)
		for {
			n, from, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			if _, err := pc.WriteTo(buf[:n], from); err != nil {
				return
			}
		}
	}()
	t.Cleanup(func() {
		pc.Close()
		<-done
	})
}

func listenLoopbackEcho(t *testing.T) netip.AddrPort {
	t.Helper()
	pc, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.MustParseAddrPort("127.0.0.1:0")))
	if err != nil {
		t.Fatal(err)
	}
	serveEcho(t, pc)
	return pc.LocalAddr().(*net.UDPAddr).AddrPort()
}

func awaitDirectPath(t *testing.T, ctx context.Context, from *tsnet.Server, to netip.Addr) string {
	t.Helper()
	lc, err := from.LocalClient()
	if err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(directPathWaitLimit)
	for {
		pingCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
		res, err := lc.Ping(pingCtx, to, tailcfg.PingDisco)
		cancel()
		if err == nil && res.Endpoint != "" {
			return res.Endpoint
		}
		if time.Now().After(deadline) {
			t.Fatalf("no direct tailnet path to %v within %v: last result %+v, error %v", to, directPathWaitLimit, res, err)
		}
		time.Sleep(100 * time.Millisecond)
	}
}

func TestRelayAddsUnderThreeMillisecondsP50AtTwelveMbpsWithOnePercentLoss(t *testing.T) {
	run := durationFromEnv(t, measureDurationEnv, defaultMeasureRun)
	relayDelay := durationFromEnv(t, relayDelayEnv, 0)
	ctx, cancel := context.WithTimeout(context.Background(), tailnetStartWaitLimit+3*(run+5*time.Second))
	defer cancel()
	t.Logf("offered load %d bit/s in %d-byte datagrams, %.0f%% sender-side random loss, %v for each path, relay delay %v for each datagram",
		offeredBitsPerSecond, probeBytes, senderLossRate*100, run, relayDelay)

	baselineConn, err := net.DialUDP("udp4", nil, net.UDPAddrFromAddrPort(listenLoopbackEcho(t)))
	if err != nil {
		t.Fatal(err)
	}
	defer baselineConn.Close()
	baseline := measurePath(t, "loopback", baselineConn, run, 1)

	host, client := startTestTailnet(t, ctx)
	hostIP4, _ := host.TailscaleIPs()
	clientIP4, _ := client.TailscaleIPs()
	t.Logf("direct tailnet path from client %v to host %v via %s", clientIP4, hostIP4, awaitDirectPath(t, ctx, client, hostIP4))

	directEcho, err := host.ListenPacket("udp", netip.AddrPortFrom(hostIP4, hostDirectEchoPort).String())
	if err != nil {
		t.Fatal(err)
	}
	serveEcho(t, directEcho)
	directConn, err := client.Dial(ctx, "udp", netip.AddrPortFrom(hostIP4, hostDirectEchoPort).String())
	if err != nil {
		t.Fatal(err)
	}
	defer directConn.Close()
	direct := measurePath(t, "tsnet", directConn, run, 2)

	_, _, relayConn := dialTailnetRelay(t, ctx, host, client, delayEachDatagram(listenTailnetRelay(t, host), relayDelay))
	viaRelay := measurePath(t, "tsnet+relay", relayConn, run, 3)

	added := viaRelay.percentile(0.50) - baseline.percentile(0.50)
	t.Logf("relay route adds %v to p50 over loopback (limit %v), %v to p95; the relay alone adds %v to p50 over tsnet",
		added, relayAddedP50Limit,
		viaRelay.percentile(0.95)-baseline.percentile(0.95),
		viaRelay.percentile(0.50)-direct.percentile(0.50))
	if viaRelay.lossPercent() > relayLossLimitPercent {
		t.Errorf("relay route loses %.2f%% of datagrams; want at most %.1f%%", viaRelay.lossPercent(), relayLossLimitPercent)
	}
	if added >= relayAddedP50Limit {
		t.Errorf("relay route adds %v to p50 RTT; want under %v", added, relayAddedP50Limit)
	}
}
