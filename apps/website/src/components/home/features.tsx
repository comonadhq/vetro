import { features, site } from "@/lib/site";

export function Features() {
  return (
    <section className="border-t border-border" id="features">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <p className="font-mono text-xs text-muted-foreground">03</p>
        <h2 className="mt-3 max-w-xl text-3xl tracking-tight md:text-4xl">What the current beta does.</h2>
        <p className="mt-4 max-w-2xl text-sm leading-7 text-muted-foreground">
          Vetro Host {site.version} is the public pre-release. The list below is what that build can do.
        </p>
      </div>
      <ul className="mx-auto grid max-w-6xl border-t border-border sm:grid-cols-2">
        {features.map((feature) => (
          <li
            className="border-b border-border px-4 py-8 sm:[&:nth-child(odd)]:border-r md:px-6"
            key={feature.title}
          >
            <h3 className="text-base font-medium">{feature.title}</h3>
            <p className="mt-2 text-sm leading-6 text-muted-foreground">{feature.body}</p>
          </li>
        ))}
      </ul>
    </section>
  );
}
