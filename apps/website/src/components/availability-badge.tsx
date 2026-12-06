import { availabilityLabels, type Availability } from "@/lib/rich-text";
import { cn } from "@/lib/utils";

export function AvailabilityBadge({
  availability,
  className,
}: {
  readonly availability: Availability;
  readonly className?: string;
}) {
  return (
    <span
      className={cn(
        "inline-flex items-center rounded-full border border-border bg-muted px-2 py-0.5 align-middle text-[11px] leading-none font-medium whitespace-nowrap text-muted-foreground",
        className,
      )}
    >
      {availabilityLabels[availability]}
    </span>
  );
}
