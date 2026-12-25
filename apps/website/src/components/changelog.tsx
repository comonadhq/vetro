import type { ReactNode } from "react";

import { DownloadForMac } from "@/components/download-for-mac";
import { betaLead, changelog, changelogLead, nextNotes, type ChangelogEntry } from "@/lib/changelog";
import { formatUpdated } from "@/lib/guides";
import { newestMacRelease, type MacRelease } from "@/lib/mac-release";
import { fact, releaseText } from "@/lib/release-copy";
import { releasePageUrl } from "@/lib/site";

function Version({ id, title, facts, children }: {
  readonly id: string;
  readonly title: string;
  readonly facts: ReactNode;
  readonly children: ReactNode;
}) {
  return (
    <section
      aria-labelledby={id}
      className="grid gap-x-10 gap-y-5 border-t border-border py-10 md:grid-cols-[11rem_1fr] md:py-12"
    >
      <div className="md:sticky md:top-24 md:self-start">
        <h2 className="text-2xl font-semibold tracking-tight" id={id}>
          <a className="hover:underline" href={`#${id}`}>
            {title}
          </a>
        </h2>
        <div className="mt-1.5 space-y-1 text-sm leading-6 text-muted-foreground">{facts}</div>
      </div>
      <div className="min-w-0">{children}</div>
    </section>
  );
}

function Notes({ items }: { readonly items: readonly string[] }) {
  return (
    <ul className="space-y-2.5 text-base leading-7">
      {items.map((item) => (
        <li className="relative pl-5" key={item}>
          <span aria-hidden className="absolute top-3 left-0 size-1.5 rounded-full bg-foreground/35" />
          {item}
        </li>
      ))}
    </ul>
  );
}

function NextVersion({ builds, isOffered }: {
  readonly builds: readonly MacRelease[];
  readonly isOffered: boolean;
}) {
  const facts = builds.length > 0 ? (
    builds.map((build) => (
      <p key={build.version}>
        {releaseText(fact.macRelease, build)}
        <br />
        {formatUpdated(build.publishedOn)}
      </p>
    ))
  ) : (
    <p>Not released yet</p>
  );
  return (
    <Version facts={facts} id={`v${nextNotes.name}`} title={nextNotes.name}>
      <div className="rounded-3xl border border-border bg-surface p-6 sm:p-7">
        <p className="text-lg leading-7 font-semibold tracking-tight">{nextNotes.advice}</p>
        <p className="mt-2 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
          {nextNotes.adviceReason}
        </p>
      </div>
      <div className="mt-9 space-y-9">
        {nextNotes.groups.map((group) => (
          <div key={group.title}>
            <h3 className="mb-3 text-lg font-semibold tracking-tight">{group.title}</h3>
            <Notes items={group.items} />
          </div>
        ))}
      </div>
      {isOffered ? (
        <div className="mt-9">
          <DownloadForMac />
        </div>
      ) : null}
    </Version>
  );
}

function PublicVersion({ entry }: { readonly entry: ChangelogEntry }) {
  return (
    <Version
      facts={
        <>
          {entry.release ? <p>{formatUpdated(entry.release.publishedOn)}</p> : null}
          <p>
            <a className="underline underline-offset-4 hover:text-foreground" href={releasePageUrl(entry.version)}>
              Release on GitHub
            </a>
          </p>
        </>
      }
      id={`v${entry.version}`}
      title={entry.version}
    >
      <Notes items={entry.notes} />
    </Version>
  );
}

export function Changelog({ releases }: { readonly releases: readonly MacRelease[] }) {
  const { nextBuilds, entries } = changelog(releases);
  const offered = newestMacRelease(releases);
  return (
    <main className="mx-auto max-w-5xl px-4 py-16 md:px-6 md:py-20" id="content">
      <h1 className="text-4xl font-semibold tracking-tight text-balance sm:text-5xl">{"What's new"}</h1>
      <p className="mt-4 max-w-2xl text-lg leading-8 text-muted-foreground">{changelogLead}</p>
      <div className="mt-12">
        <NextVersion builds={nextBuilds} isOffered={nextBuilds.some((build) => build === offered)} />
        <p className="border-t border-border py-8 text-base leading-7 text-muted-foreground">{betaLead}</p>
        {entries.map((entry) => (
          <PublicVersion entry={entry} key={entry.version} />
        ))}
      </div>
    </main>
  );
}
