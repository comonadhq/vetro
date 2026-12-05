import { ComingIn10 } from "@/components/coming-in-10";
import { specsComing, specsLine } from "@/lib/page-copy";

export function Specs() {
  return (
    <section className="border-b border-border">
      <div className="mx-auto max-w-6xl px-4 py-10 md:px-6">
        <p className="text-base leading-7">{specsLine}</p>
        <p className="mt-4 text-base leading-7 text-muted-foreground">
          <ComingIn10 /> {specsComing}
        </p>
      </div>
    </section>
  );
}
