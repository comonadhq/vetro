package node

import (
	"errors"
	"net"
	"net/netip"
	"sync"
)

const maxDatagramBytes = 65535

var loopbackAddr = netip.AddrFrom4([4]byte{127, 0, 0, 1})

type packetPath struct {
	port     uint16
	loopback *net.UDPConn
	tailnet  net.Conn
	wg       sync.WaitGroup

	mu     sync.Mutex
	sender netip.AddrPort
}

func openPacketPath(tailnet net.Conn) (*packetPath, error) {
	loopback, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.AddrPortFrom(loopbackAddr, 0)))
	if err != nil {
		return nil, err
	}
	local, ok := loopback.LocalAddr().(*net.UDPAddr)
	if !ok {
		loopback.Close()
		return nil, errors.New("node: loopback socket has no UDP address")
	}
	p := &packetPath{port: local.AddrPort().Port(), loopback: loopback, tailnet: tailnet}
	p.wg.Add(2)
	go p.copyToTailnet()
	go p.copyToLoopback()
	return p, nil
}

func (p *packetPath) copyToTailnet() {
	defer p.wg.Done()
	buf := make([]byte, maxDatagramBytes)
	for {
		n, from, err := p.loopback.ReadFromUDPAddrPort(buf)
		if err != nil {
			return
		}
		if !p.admitSender(from) {
			continue
		}
		if _, err := p.tailnet.Write(buf[:n]); errors.Is(err, net.ErrClosed) {
			return
		}
	}
}

func (p *packetPath) admitSender(from netip.AddrPort) bool {
	if from.Addr() != loopbackAddr {
		return false
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if !p.sender.IsValid() {
		p.sender = from
	}
	return p.sender == from
}

func (p *packetPath) copyToLoopback() {
	defer p.wg.Done()
	buf := make([]byte, maxDatagramBytes)
	for {
		n, err := p.tailnet.Read(buf)
		if err != nil {
			return
		}
		p.mu.Lock()
		sender := p.sender
		p.mu.Unlock()
		if !sender.IsValid() {
			continue
		}
		if _, err := p.loopback.WriteToUDPAddrPort(buf[:n], sender); errors.Is(err, net.ErrClosed) {
			return
		}
	}
}

func (p *packetPath) close() {
	p.loopback.Close()
	p.tailnet.Close()
	p.wg.Wait()
}
