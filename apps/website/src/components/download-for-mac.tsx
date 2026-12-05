import { Button } from "@/components/ui/button";
import { site } from "@/lib/site";
import { cn } from "@/lib/utils";

export function DownloadForMac({
  className,
  compact = false,
}: {
  readonly className?: string;
  readonly compact?: boolean;
}) {
  return (
    <Button asChild className={cn(compact ? "h-11 px-3 sm:px-4" : "h-12 px-6 text-base sm:h-14", className)}>
      <a href={site.dmgUrl}>Download for Mac</a>
    </Button>
  );
}
