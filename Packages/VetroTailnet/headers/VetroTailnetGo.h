#ifndef VETRO_TAILNET_GO_H
#define VETRO_TAILNET_GO_H

/// Returns the linked tailscale.com module as "tailscale.com@<version>".
/// Free the result with VetroTailnetFreeString.
char *_Nonnull VetroTailnetVersion(void);

/// Frees a string that a VetroTailnet function returned.
void VetroTailnetFreeString(char *_Nonnull s);

#endif
