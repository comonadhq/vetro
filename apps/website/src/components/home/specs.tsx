import { AvailabilityBadge } from "@/components/availability-badge";
import { specsComing, specsLater, specsLine } from "@/lib/page-copy";

export function Specs() {
  return (
    <section className="border-b border-border">
      <div className="mx-auto max-w-6xl px-4 py-10 md:px-6">
        <p className="text-base leading-7">{specsLine}</p>
        <p className="mt-4 text-base leading-7 text-muted-foreground">
          <AvailabilityBadge availability="1.0" /> {specsComing}
        </p>
        <p className="mt-4 text-base leading-7 text-muted-foreground">
          <AvailabilityBadge availability="later" /> {specsLater}
        </p>
      </div>
    </section>
  );
}
