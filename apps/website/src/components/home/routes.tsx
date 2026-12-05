import { guidePath } from "@/lib/guides";

const routes = [
  {
    index: "01",
    name: "Your own network",
    body: "The iPhone or iPad finds the Mac on your Wi-Fi with Bonjour. The session runs QUIC on the network you are already on. The Mac does not open an inbound router port. This is the free tier: one paired Mac, with full controls.",
  },
  {
    index: "02",
    name: "Tailscale",
    body: "Off that network, both devices use your Tailscale mesh, still over QUIC. The Mac can accept any peer, or limit peers to specific logins or tags. This route is part of Vetro Personal.",
  },
  {
    index: "03",
    name: "A Cloudflare Tunnel you run",
    body: "You run cloudflared. Input and video use two loopback WebSocket lanes, /v1/ws/control and /v1/ws/media, so a click is not stuck behind a video frame. The Mac can require a Cloudflare Access token before the upgrade. This route is part of Vetro Personal.",
  },
] as const;

export function Routes() {
  return (
    <section id="at-home-or-away">
      <div className="mx-auto grid max-w-6xl border-b border-border md:grid-cols-2">
        <div className="px-4 py-16 md:px-6 md:py-20">
          <p className="font-mono text-xs text-muted-foreground">At home, or when you are out</p>
          <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">Same session. Three ways to reach the Mac.</h2>
        </div>
        <div className="border-t border-border px-4 py-16 md:border-t-0 md:border-l md:px-6 md:py-20">
          <p className="text-base leading-7 text-muted-foreground">
            Vetro for Mac shows the display and accepts input only after a paired iPhone or iPad finishes the
            handshake. It tries your own network first, then Tailscale, then a Cloudflare Tunnel. If the network
            changes, it starts that list again.
          </p>
          <p className="mt-4 text-base leading-7 text-muted-foreground">
            A Quick Tunnel is an opt-in Cloudflare Tunnel. It stays off until you turn it on, pairing through it
            needs approval on the Mac, and it expires when idle.
          </p>
          <p className="mt-4 text-base leading-7">
            <a className="underline underline-offset-4" href={guidePath("use-mac-from-another-room")}>
              At home
            </a>
            {" · "}
            <a className="underline underline-offset-4" href={guidePath("use-mac-when-away")}>
              When you are away
            </a>
          </p>
        </div>
      </div>
      <ol className="mx-auto grid max-w-6xl md:grid-cols-3">
        {routes.map((route) => (
          <li
            className="border-b border-border px-4 py-10 last:border-b-0 md:border-r md:border-b-0 md:px-6 md:last:border-r-0"
            key={route.name}
          >
            <p className="font-mono text-xs text-muted-foreground">{route.index}</p>
            <h3 className="mt-3 text-xl tracking-tight">{route.name}</h3>
            <p className="mt-4 text-base leading-7 text-muted-foreground">{route.body}</p>
          </li>
        ))}
      </ol>
    </section>
  );
}
