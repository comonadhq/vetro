package node

import (
	"cmp"
	"errors"
	"net/netip"
	"slices"
	"strings"
	"time"

	"tailscale.com/client/tailscale/apitype"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
)

const (
	PingReply    = "reply"
	PingTimedOut = "timedOut"
)

// PingResult is a reply with its latency, or a timeout. Kind is PingReply or PingTimedOut.
type PingResult struct {
	Kind           string  `json:"kind"`
	LatencySeconds float64 `json:"latencySeconds,omitempty"`
}

// Status is one status read. Each optional value is null when the node has none.
type Status struct {
	BackendState    string  `json:"backendState"`
	SignInURL       *string `json:"signInURL"`
	Self            *Self   `json:"self"`
	HomeRelayRegion *string `json:"homeRelayRegion"`
	Peers           []Peer  `json:"peers"`
}

// Self is the node identity. NodeName is the name that Tailscale gives back, and KeyExpiry is RFC 3339.
type Self struct {
	StableNodeID   string   `json:"stableNodeID"`
	NodeName       string   `json:"nodeName"`
	LoginName      string   `json:"loginName"`
	TailnetName    string   `json:"tailnetName"`
	MagicDNSSuffix string   `json:"magicDNSSuffix"`
	Addresses      []string `json:"addresses"`
	KeyExpiry      *string  `json:"keyExpiry"`
}

// Peer holds the path inputs of one peer. It never reads the peer home relay region.
type Peer struct {
	StableNodeID     string      `json:"stableNodeID"`
	HostName         string      `json:"hostName"`
	DNSName          string      `json:"dnsName"`
	Online           bool        `json:"online"`
	CurrentAddress   *string     `json:"currentAddress"`
	PeerRelayAddress *string     `json:"peerRelayAddress"`
	Active           bool        `json:"active"`
	LastPing         *PingResult `json:"lastPing"`
}

// Whois keeps the field names of the LocalAPI whois response.
type Whois struct {
	Node        WhoisNode    `json:"Node"`
	UserProfile WhoisProfile `json:"UserProfile"`
}

type WhoisNode struct {
	ID       int64    `json:"ID"`
	StableID string   `json:"StableID"`
	Tags     []string `json:"Tags"`
	Online   *bool    `json:"Online"`
	Expired  bool     `json:"Expired"`
}

type WhoisProfile struct {
	LoginName string `json:"LoginName"`
}

func statusFromIPN(st *ipnstate.Status, pings map[tailcfg.StableNodeID]PingResult) Status {
	out := Status{
		BackendState: st.BackendState,
		SignInURL:    nonEmpty(st.AuthURL),
		Peers:        make([]Peer, 0, len(st.Peer)),
	}
	if self := st.Self; self != nil {
		out.HomeRelayRegion = nonEmpty(self.Relay)
		if self.ID != "" {
			out.Self = selfFromIPN(st, self)
		}
	}
	for _, peer := range st.Peer {
		p := Peer{
			StableNodeID:     string(peer.ID),
			HostName:         peer.HostName,
			DNSName:          peer.DNSName,
			Online:           peer.Online,
			CurrentAddress:   nonEmpty(peer.CurAddr),
			PeerRelayAddress: nonEmpty(peer.PeerRelay),
			Active:           peer.Active,
		}
		if result, ok := pings[peer.ID]; ok {
			p.LastPing = &result
		}
		out.Peers = append(out.Peers, p)
	}
	slices.SortFunc(out.Peers, func(a, b Peer) int { return strings.Compare(a.StableNodeID, b.StableNodeID) })
	return out
}

func selfFromIPN(st *ipnstate.Status, self *ipnstate.PeerStatus) *Self {
	label, _, _ := strings.Cut(self.DNSName, ".")
	out := &Self{
		StableNodeID: string(self.ID),
		NodeName:     cmp.Or(label, self.HostName),
		LoginName:    st.User[self.UserID].LoginName,
		Addresses:    addressStrings(self.TailscaleIPs),
	}
	if tailnet := st.CurrentTailnet; tailnet != nil {
		out.TailnetName = tailnet.Name
		out.MagicDNSSuffix = tailnet.MagicDNSSuffix
	}
	if self.KeyExpiry != nil {
		expiry := self.KeyExpiry.UTC().Format(time.RFC3339)
		out.KeyExpiry = &expiry
	}
	return out
}

func whoisFromAPI(res *apitype.WhoIsResponse) (Whois, error) {
	if res.Node == nil {
		return Whois{}, errors.New("node: whois response has no node")
	}
	out := Whois{Node: WhoisNode{
		ID:       int64(res.Node.ID),
		StableID: string(res.Node.StableID),
		Tags:     res.Node.Tags,
		Online:   res.Node.Online,
		Expired:  res.Node.Expired,
	}}
	if res.UserProfile != nil {
		out.UserProfile.LoginName = res.UserProfile.LoginName
	}
	return out, nil
}

func addressStrings(addrs []netip.Addr) []string {
	out := make([]string, 0, len(addrs))
	for _, addr := range addrs {
		out = append(out, addr.String())
	}
	return out
}

func nonEmpty(s string) *string {
	if s == "" {
		return nil
	}
	return &s
}
