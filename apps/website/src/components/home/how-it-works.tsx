import { routes } from "@/lib/site";

export function HowItWorks() {
  return (
    <section id="how-it-works">
      <div className="mx-auto grid max-w-6xl border-b border-border md:grid-cols-2">
        <div className="px-4 py-16 md:px-6 md:py-20">
          <p className="font-mono text-xs text-muted-foreground">01</p>
          <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">Three routes. Same session.</h2>
        </div>
        <div className="border-t border-border px-4 py-16 md:border-t-0 md:border-l md:px-6 md:py-20">
          <p className="text-sm leading-7 text-muted-foreground">
            Vetro Host on the Mac captures the display and accepts input only after a paired client finishes the
            handshake. The client tries routes in order: local network, then Tailscale, then Cloudflare Tunnel.
            Quick Tunnels stay off unless you turn them on.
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
            <p className="mt-1 font-mono text-xs text-muted-foreground">{route.transport}</p>
            <p className="mt-4 text-sm leading-6 text-muted-foreground">{route.body}</p>
          </li>
        ))}
      </ol>
    </section>
  );
}
