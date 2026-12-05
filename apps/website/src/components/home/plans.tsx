import { guidePath } from "@/lib/guides";
import { site } from "@/lib/site";

const plans = [
  {
    name: "Free",
    price: "Vetro for Mac included",
    body: "One paired Mac on your own network, with full controls on that Mac. Vetro for Mac is free in every version.",
  },
  {
    name: "Personal",
    price: "$24.99 / year or $49.99 once",
    body: "A paid tier in Vetro for iPhone and iPad. Unlimited Macs, Device Groups, Tailscale, and a Cloudflare Tunnel you run yourself. Official builds bill on the device with StoreKit 2. Device Groups are collections of paired Macs you name yourself.",
  },
] as const;

export function Plans() {
  return (
    <section className="border-t border-border" id="plans">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <p className="font-mono text-xs text-muted-foreground">Plans</p>
        <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">Vetro for Mac is free.</h2>
        <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">
          Vetro for iPhone and iPad has a free tier and a paid Personal tier. The prices below are the fallback
          prices in the app, in US dollars. There is no Vetro account and no third-party purchase SDK.
        </p>
      </div>
      <ul className="mx-auto grid max-w-6xl border-t border-border md:grid-cols-3">
        {plans.map((plan) => (
          <li className="border-b border-border px-4 py-8 md:border-r md:border-b-0 md:px-6" key={plan.name}>
            <h3 className="text-base font-medium">{plan.name}</h3>
            <p className="mt-2 font-mono text-sm">{plan.price}</p>
            <p className="mt-4 text-base leading-7 text-muted-foreground">{plan.body}</p>
          </li>
        ))}
        <li className="border-b border-border px-4 py-8 last:border-b-0 md:border-b-0 md:px-6">
          <h3 className="text-base font-medium">Self-build</h3>
          <p className="mt-2 font-mono text-sm">MIT source</p>
          <p className="mt-4 text-base leading-7 text-muted-foreground">The source is MIT.</p>
          <a className="mt-4 inline-block text-base underline underline-offset-4" href={guidePath("build-vetro-yourself")}>
            Build Vetro yourself
          </a>
          <a className="mt-2 block text-sm underline underline-offset-4 text-muted-foreground" href={site.selfBuildUrl}>
            Self-building guide
          </a>
        </li>
      </ul>
    </section>
  );
}
