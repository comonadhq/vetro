import { Download } from "lucide-react";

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
    <Button
      className={cn(
        "cta-primary rounded-lg font-semibold tracking-tight",
        compact ? "h-9 px-3 text-xs sm:px-3.5 sm:text-sm" : "h-12 px-6 text-base",
        className,
      )}
      render={<a href={site.downloadPath} />}
    >
      <Download aria-hidden className={compact ? "size-3.5" : "size-4"} />
      <span>Download for Mac</span>
    </Button>
  );
}
