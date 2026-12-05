import { plans } from "@/lib/site";

export function Plans() {
  return (
    <section className="border-t border-border" id="plans">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <p className="font-mono text-xs text-muted-foreground">04</p>
        <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">The host is free.</h2>
        <p className="mt-4 max-w-2xl text-sm leading-7 text-muted-foreground">
          Official iPhone and iPad builds use StoreKit 2. Prices below are the fallback prices in the client. There
          is no Vetro account and no third-party purchase SDK. Device Groups are part of Personal.
        </p>
      </div>
      <ul className="mx-auto grid max-w-6xl border-t border-border md:grid-cols-3">
        {plans.map((plan) => (
          <li
            className="border-b border-border px-4 py-8 last:border-b-0 md:border-r md:border-b-0 md:px-6 md:last:border-r-0"
            key={plan.name}
          >
            <h3 className="text-base font-medium">{plan.name}</h3>
            <p className="mt-2 font-mono text-sm">{plan.price}</p>
            <p className="mt-4 text-sm leading-6 text-muted-foreground">{plan.body}</p>
            {"href" in plan && plan.href ? (
              <a className="mt-4 inline-block text-sm underline underline-offset-4" href={plan.href}>
                {plan.link}
              </a>
            ) : null}
          </li>
        ))}
      </ul>
    </section>
  );
}
