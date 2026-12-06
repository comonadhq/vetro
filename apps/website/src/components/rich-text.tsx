import { AvailabilityBadge } from "@/components/availability-badge";
import { type TextRun } from "@/lib/rich-text";

export function RichText({ runs }: { readonly runs: readonly TextRun[] }) {
  return (
    <>
      {runs.map((run, index) => {
        const body = run.code ? <code className="font-mono text-[13px]">{run.text}</code> : run.text;
        const content = run.href ? (
          <a className="underline underline-offset-4" href={run.href}>
            {body}
          </a>
        ) : (
          body
        );
        if (run.availability) {
          return (
            <span key={index}>
              <AvailabilityBadge availability={run.availability} /> {content}
            </span>
          );
        }
        return <span key={index}>{content}</span>;
      })}
    </>
  );
}

export function RichParagraphs({
  paragraphs,
  className = "text-base leading-7 text-muted-foreground",
}: {
  readonly paragraphs: readonly (readonly TextRun[])[];
  readonly className?: string;
}) {
  return (
    <div className="space-y-4">
      {paragraphs.map((runs, index) => (
        <p className={className} key={index}>
          <RichText runs={runs} />
        </p>
      ))}
    </div>
  );
}
