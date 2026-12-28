"use client";

import { Pause, Play } from "lucide-react";
import { useTheme } from "next-themes";
import { Fragment, useEffect, useRef, useState, useSyncExternalStore } from "react";

import {
  clipDescription,
  clipLooks,
  clipMovie,
  clipPlays,
  clipPoster,
  clipSizes,
  clipStopped,
  clipView,
  lessMotionQuery,
  mostOfTheClip,
  narrowClipQuery,
  wideClipQuery,
  type ClipChoice,
  type ClipView,
} from "@/lib/hero-clip";
import { cn } from "@/lib/utils";

function useMedia(query: string, onServer: boolean): boolean {
  return useSyncExternalStore(
    (onChange) => {
      const media = window.matchMedia(query);
      media.addEventListener("change", onChange);
      return () => media.removeEventListener("change", onChange);
    },
    () => window.matchMedia(query).matches,
    () => onServer,
  );
}

export function HeroClip({ className }: { readonly className?: string } = {}) {
  const frame = useRef<HTMLDivElement>(null);
  const video = useRef<HTMLVideoElement>(null);
  const [view, setView] = useState<ClipView>("none");
  const [choice, setChoice] = useState<ClipChoice>("none");
  const [shownMovie, setShownMovie] = useState("");
  const isWide = useMedia(wideClipQuery, false);
  const wantsLessMotion = useMedia(lessMotionQuery, true);
  const { resolvedTheme } = useTheme();

  const plays = clipPlays({ view, wantsLessMotion, choice });
  const movie = clipMovie(isWide ? "wide" : "narrow", resolvedTheme === "dark" ? "dark" : "light");
  const isLoaded = plays || shownMovie === movie;

  useEffect(() => {
    const element = frame.current;
    if (element === null) {
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        const last = entries.at(-1);
        setView(last === undefined ? "none" : clipView(last.isIntersecting, last.intersectionRatio));
      },
      { threshold: [0, mostOfTheClip] },
    );
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    const element = video.current;
    if (element === null) {
      return;
    }
    if (!plays) {
      element.pause();
      return;
    }
    element.play().catch((error: unknown) => {
      if (clipStopped(error)) {
        setChoice("pause");
      }
    });
  }, [plays, movie]);

  return (
    <div
      className={cn(
        "relative mx-auto aspect-[2/3] w-full max-w-[21rem] overflow-hidden rounded-3xl border border-border bg-surface md:aspect-[8/5] md:max-w-5xl",
        className,
      )}
      ref={frame}
    >
      <Posters />
      {isLoaded ? (
        <video
          aria-hidden
          className={cn(
            "absolute inset-0 size-full object-cover transition-opacity duration-200",
            shownMovie === movie ? "opacity-100" : "opacity-0",
          )}
          disablePictureInPicture
          key={movie}
          loop
          muted
          onError={() => {
            setChoice("pause");
            setShownMovie("");
          }}
          onPlaying={() => setShownMovie(movie)}
          playsInline
          preload="auto"
          ref={video}
          src={movie}
          tabIndex={-1}
        />
      ) : null}
      <button
        aria-label={plays ? "Pause the clip" : "Play the clip"}
        className="absolute right-3 bottom-3 inline-flex size-11 cursor-pointer items-center justify-center rounded-full border border-border bg-background/85 text-foreground transition-colors hover:bg-foreground hover:text-background"
        onClick={() => setChoice(plays ? "pause" : "play")}
        type="button"
      >
        {plays ? <Pause aria-hidden className="size-4" /> : <Play aria-hidden className="size-4" />}
      </button>
    </div>
  );
}

function Posters() {
  return clipLooks.map((look) => (
    <Fragment key={look}>
      <link
        as="image"
        fetchPriority="high"
        href={clipPoster("wide", look)}
        media={`(prefers-color-scheme: ${look}) and ${wideClipQuery}`}
        rel="preload"
      />
      <link
        as="image"
        fetchPriority="high"
        href={clipPoster("narrow", look)}
        media={`(prefers-color-scheme: ${look}) and ${narrowClipQuery}`}
        rel="preload"
      />
      <picture className={look === "light" ? "block dark:hidden" : "hidden dark:block"}>
        <source
          height={clipSizes.wide.height}
          media={wideClipQuery}
          srcSet={clipPoster("wide", look)}
          width={clipSizes.wide.width}
        />
        <img
          alt={clipDescription}
          className="block h-auto w-full"
          decoding="async"
          height={clipSizes.narrow.height}
          loading="lazy"
          src={clipPoster("narrow", look)}
          width={clipSizes.narrow.width}
        />
      </picture>
    </Fragment>
  ));
}
