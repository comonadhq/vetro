package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"time"

	"tailscale.com/net/netns"
	"tailscale.com/tsnet"
	"tailscale.com/types/logger"

	"github.com/comonadhq/vetro/tailnet/node"
)

const runLimit = 60 * time.Second

func main() {
	mode := flag.String("mode", "", "vetro or stock")
	controlURL := flag.String("control", "", "control URL")
	dir := flag.String("dir", "", "state directory")
	peers := flag.Int("peers", 0, "peers that the node waits for before it prints running")
	flag.Parse()
	netns.SetEnabled(false)
	ctx, cancel := context.WithTimeout(context.Background(), runLimit)
	defer cancel()
	if err := run(ctx, *mode, *controlURL, *dir, *peers); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(ctx context.Context, mode, controlURL, dir string, peers int) error {
	switch mode {
	case "vetro":
		return runVetroNode(ctx, controlURL, dir, peers)
	case "stock":
		return runStockNode(ctx, controlURL, dir, peers)
	default:
		return fmt.Errorf("unknown mode %q", mode)
	}
}

func holdWhileStdinIsOpen() error {
	if _, err := fmt.Println("running"); err != nil {
		return err
	}
	_, err := io.Copy(io.Discard, os.Stdin)
	return err
}

func runVetroNode(ctx context.Context, controlURL, dir string, peers int) error {
	n, err := node.New(node.Config{Hostname: "lognode-vetro", Dir: dir, StateKey: [32]byte{0x4c}, ControlURL: controlURL})
	if err != nil {
		return err
	}
	if err := n.Start(); err != nil {
		return errors.Join(err, n.Close())
	}
	for {
		st, err := n.Status(ctx)
		if err == nil && st.BackendState == "Running" && len(st.Peers) >= peers {
			return errors.Join(holdWhileStdinIsOpen(), n.Close())
		}
		select {
		case <-ctx.Done():
			return errors.Join(ctx.Err(), n.Close())
		case <-time.After(100 * time.Millisecond):
		}
	}
}

func runStockNode(ctx context.Context, controlURL, dir string, peers int) error {
	s := &tsnet.Server{Dir: dir, ControlURL: controlURL, Hostname: "lognode-stock", Logf: logger.Discard, UserLogf: logger.Discard}
	if _, err := s.Up(ctx); err != nil {
		return errors.Join(err, s.Close())
	}
	lc, err := s.LocalClient()
	if err != nil {
		return errors.Join(err, s.Close())
	}
	for {
		st, err := lc.Status(ctx)
		if err == nil && len(st.Peer) >= peers {
			return errors.Join(holdWhileStdinIsOpen(), s.Close())
		}
		select {
		case <-ctx.Done():
			return errors.Join(ctx.Err(), s.Close())
		case <-time.After(100 * time.Millisecond):
		}
	}
}
