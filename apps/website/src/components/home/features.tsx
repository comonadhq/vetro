import { AvailabilityBadge } from "@/components/availability-badge";
import { RichText } from "@/components/rich-text";
import { curious, featureGroups, featuresHeading, plans, plansHeading, standouts } from "@/lib/features";

export function Features() {
  return (
    <section className="border-b border-border" id="what-you-can-do">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <h2 className="max-w-xl text-3xl tracking-tight md:text-4xl">{featuresHeading}</h2>
      </div>
      <ul className="mx-auto grid max-w-6xl border-t border-border md:grid-cols-3">
        {standouts.map((card) => (
          <li
            className="border-b border-border px-4 py-10 md:border-r md:border-b-0 md:px-6 md:py-12 md:last:border-r-0"
            key={card.title}
          >
            <h3 className="text-2xl tracking-tight">
              {card.title}
              {card.availability ? <AvailabilityBadge availability={card.availability} className="ml-2" /> : null}
            </h3>
            <p className="mt-4 text-base leading-7 text-muted-foreground">
              <RichText runs={card.body} />
            </p>
          </li>
        ))}
      </ul>
      {featureGroups.map((group) => (
        <div id={group.id} key={group.heading}>
          <div className="mx-auto max-w-6xl border-t border-border px-4 py-10 md:px-6">
            <h3 className="text-2xl tracking-tight">{group.heading}</h3>
          </div>
          <ul className="mx-auto max-w-6xl border-t border-border">
            {group.items.map((item) => (
              <li className="border-b border-border px-4 py-6 md:px-6" key={item.title}>
                <h4 className="text-base font-medium">
                  {item.title}
                  {item.availability ? <AvailabilityBadge availability={item.availability} className="ml-2" /> : null}
                </h4>
                {item.body ? (
                  <p className="mt-2 text-base leading-7 text-muted-foreground">
                    <RichText runs={item.body} />
                  </p>
                ) : null}
              </li>
            ))}
          </ul>
        </div>
      ))}
    </section>
  );
}

export function Plans() {
  return (
    <section className="border-b border-border" id="plans">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <h2 className="max-w-xl text-3xl tracking-tight md:text-4xl">{plansHeading}</h2>
      </div>
      <ul className="mx-auto grid max-w-6xl border-t border-border md:grid-cols-2">
        {plans.map((plan) => (
          <li className="border-b border-border px-4 py-8 md:border-r md:px-6 md:[&:nth-child(2n)]:border-r-0" key={plan.title}>
            <h3 className="text-base font-medium">{plan.title}</h3>
            {plan.body.length > 0 ? (
              <p className="mt-3 text-base leading-7 text-muted-foreground">
                <RichText runs={plan.body} />
              </p>
            ) : null}
          </li>
        ))}
      </ul>
    </section>
  );
}

export function Curious() {
  return (
    <section className="border-b border-border">
      <div className="mx-auto max-w-6xl px-4 py-10 md:px-6">
        <details>
          <summary className="cursor-pointer text-base font-medium">For the curious</summary>
          <div className="mt-6 space-y-6">
            {curious.map((section) => (
              <div key={section.heading}>
                <p className="text-base font-medium">{section.heading}</p>
                <p className="mt-2 text-base leading-7 text-muted-foreground">
                  <RichText runs={section.runs} />
                </p>
              </div>
            ))}
          </div>
        </details>
      </div>
    </section>
  );
}
