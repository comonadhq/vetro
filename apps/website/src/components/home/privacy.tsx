import { guidePath } from "@/lib/guides";

export function Privacy() {
  return (
    <section className="border-t border-border" id="privacy">
      <div className="mx-auto grid max-w-6xl md:grid-cols-[0.8fr_1.2fr]">
        <div className="border-b border-border px-4 py-16 md:border-r md:border-b-0 md:px-6 md:py-20">
          <p className="font-mono text-xs text-muted-foreground">Privacy</p>
          <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">You can see when it is in use.</h2>
          <p className="mt-5 text-base leading-7 text-muted-foreground">
            A sharing badge shows on the Mac while a session is active. View-only keeps the picture and rejects
            input. You can revoke a paired device from the Mac menu.
          </p>
        </div>
        <div className="px-4 py-16 md:px-8 md:py-20">
          <p className="text-base leading-7 text-muted-foreground">
            What you see and type is encrypted on the Mac before it leaves. That is true on your home network, on
            Tailscale, and through a Cloudflare Tunnel. A Cloudflare Tunnel still terminates ordinary TLS at the
            edge. Vetro does not treat that hop as the security boundary.
          </p>
          <p className="mt-4 text-base leading-7 text-muted-foreground">
            Vetro asks for Screen Recording and Accessibility. These are ordinary Mac permissions. It does not
            bypass the Lock Screen, Secure Input fields, or FileVault.
          </p>
          <details className="mt-8 border-t border-border pt-6">
            <summary className="cursor-pointer text-base font-medium">How the encryption works</summary>
            <div className="mt-4 space-y-4 text-base leading-7 text-muted-foreground">
              <p>
                Each session runs Noise_IKpsk2_25519_ChaChaPoly_SHA256 on Apple CryptoKit. That includes the local
                network, Tailscale, a Cloudflare Tunnel, and loopback on the Mac. Outer TLS or WireGuard is
                additional. It is not the layer the session trusts. The core that encrypts the frames has no
                third-party crypto dependency.
              </p>
              <p>
                Pairing exchanges static X25519 keys and a one-time 256-bit pre-shared key, by QR code or by typing
                the details. Manual pairing asks you to confirm a 6-digit SAS. A pairing ticket expires after two
                minutes. An unknown client key fails the first handshake message, and the Mac retains no state for
                that attempt.
              </p>
              <p>Replayed frames are rejected, and the session refuses to encrypt once its nonce counter would wrap.</p>
              <p>
                <a className="underline underline-offset-4" href={guidePath("how-vetro-encryption-works")}>
                  Read the privacy guide
                </a>
              </p>
            </div>
          </details>
        </div>
      </div>
    </section>
  );
}
