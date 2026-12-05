import { securityPoints } from "@/lib/site";

export function Security() {
  return (
    <section className="border-t border-border" id="security">
      <div className="mx-auto grid max-w-6xl md:grid-cols-[0.8fr_1.2fr]">
        <div className="border-b border-border px-4 py-16 md:border-r md:border-b-0 md:px-6 md:py-20">
          <p className="font-mono text-xs text-muted-foreground">02</p>
          <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">The tunnel sees ciphertext.</h2>
          <p className="mt-5 text-sm leading-7 text-muted-foreground">
            Cloudflare Tunnel terminates ordinary TLS at the edge. Vetro does not treat that hop as the security
            boundary. Application frames are encrypted before they leave the Mac, and the core that does it has no
            third-party crypto dependency.
          </p>
        </div>
        <ul>
          {securityPoints.map((point) => (
            <li className="border-b border-border px-4 py-8 last:border-b-0 md:px-8" key={point.title}>
              <h3 className="text-base font-medium">{point.title}</h3>
              <p className="mt-2 text-sm leading-6 text-muted-foreground">{point.body}</p>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
