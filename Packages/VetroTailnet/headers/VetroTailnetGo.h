#ifndef VETRO_TAILNET_GO_H
#define VETRO_TAILNET_GO_H

#include <stdint.h>

/// Each call that can fail returns NULL on success. On failure it returns
/// {"code":"...","message":"..."} as JSON, and it leaves each out value unset.
/// The codes are unknownHandle, invalidConfig, notStarted, peerNotFound,
/// stateUnreadable, relayFailed and failed.
/// Free each returned string with VetroTailnetFreeString.

/// Makes a node from {"hostname","dir","stateKey"} JSON with a base64 32-byte stateKey.
/// It opens the sealed state in dir and sends nothing to the network.
char *_Nullable VetroTailnetNew(const char *_Nonnull configJSON, int64_t *_Nonnull handle);

/// Connects the node to its tailnet and returns before the node runs.
char *_Nullable VetroTailnetStart(int64_t handle);

/// Writes one status read as JSON. A pending sign-in shows as signInURL.
char *_Nullable VetroTailnetStatus(int64_t handle, char *_Nullable *_Nonnull statusJSON);

/// Starts a new interactive sign-in. Read its URL from the next status.
char *_Nullable VetroTailnetBeginLogin(int64_t handle);

/// Writes the LocalAPI whois JSON of the tailnet peer at remoteAddress ("ip" or "ip:port").
/// An address that no peer owns gives peerNotFound.
char *_Nullable VetroTailnetWhois(int64_t handle, const char *_Nonnull remoteAddress, char *_Nullable *_Nonnull whoisJSON);

/// Pings the peer once with a bounded timeout and writes {"kind":"reply","latencySeconds":n}
/// or {"kind":"timedOut"}. The next status keeps the result as lastPing.
char *_Nullable VetroTailnetPing(int64_t handle, const char *_Nonnull stableNodeID, char *_Nullable *_Nonnull pingJSON);

/// Removes the sign-in of the node.
char *_Nullable VetroTailnetLogout(int64_t handle);

/// Closes each socket of the node and frees the handle. The sign-in stays in the state file.
char *_Nullable VetroTailnetClose(int64_t handle);

/// Sends each tailnet UDP flow on tailnetPort from its own loopback socket to 127.0.0.1:loopbackPort.
char *_Nullable VetroTailnetStartRelay(int64_t handle, uint16_t tailnetPort, uint16_t loopbackPort);

/// Writes the tailnet "ip:port" of the relay flow that sends from loopbackPort, or NULL for no flow.
char *_Nullable VetroTailnetRelaySource(int64_t handle, uint16_t loopbackPort, char *_Nullable *_Nonnull source);

/// Closes the relay flow of the tailnet peer peerAddress:peerPort that sends from loopbackPort a
/// short fixed time after the call, and keeps each other flow. Until then the flow still carries the
/// Host denial reply, and traffic does not delay the close. A port with no flow, or with the flow of
/// another peer, is a no-op.
char *_Nullable VetroTailnetCloseFlow(int64_t handle, uint16_t loopbackPort, const char *_Nonnull peerAddress, uint16_t peerPort);

/// Stops the relay and each of its flows.
char *_Nullable VetroTailnetCloseRelays(int64_t handle);

/// Opens a loopback UDP port that sends to the peer on tailnet port 47800 and returns its replies
/// to the first sender. Each call finds the peer address from a new status read.
char *_Nullable VetroTailnetOpenPacketPath(int64_t handle, const char *_Nonnull stableNodeID, uint16_t *_Nonnull loopbackPort);

/// Closes the packet path on loopbackPort and its tailnet socket. A port with no path is a no-op.
char *_Nullable VetroTailnetClosePacketPath(int64_t handle, uint16_t loopbackPort);

/// Returns the linked tailscale.com module as "tailscale.com@<version>".
/// Free the result with VetroTailnetFreeString.
char *_Nonnull VetroTailnetVersion(void);

/// Frees a string that a VetroTailnet function returned.
void VetroTailnetFreeString(char *_Nonnull s);

#endif
