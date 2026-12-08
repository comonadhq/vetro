import Image from "next/image";
import type { ReactNode } from "react";

import { cn } from "@/lib/utils";

export function ThemeScreen({
  lightSrc,
  darkSrc,
  width,
  height,
  alt,
  sizes,
  priority = false,
  className,
}: {
  readonly lightSrc: string;
  readonly darkSrc: string;
  readonly width: number;
  readonly height: number;
  readonly alt: string;
  readonly sizes: string;
  readonly priority?: boolean;
  readonly className?: string;
}) {
  if (priority) {
    return (
      <>
        <link as="image" fetchPriority="high" href={lightSrc} media="(prefers-color-scheme: light)" rel="preload" />
        <link as="image" fetchPriority="high" href={darkSrc} media="(prefers-color-scheme: dark)" rel="preload" />
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img
          alt={alt}
          className={cn("block h-auto w-full dark:hidden", className)}
          decoding="async"
          fetchPriority="high"
          height={height}
          src={lightSrc}
          width={width}
        />
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img
          alt={alt}
          className={cn("hidden h-auto w-full dark:block", className)}
          decoding="async"
          fetchPriority="low"
          height={height}
          loading="lazy"
          src={darkSrc}
          width={width}
        />
      </>
    );
  }

  return (
    <>
      <Image
        alt={alt}
        className={cn("block h-auto w-full dark:hidden", className)}
        height={height}
        sizes={sizes}
        src={lightSrc}
        width={width}
      />
      <Image
        alt={alt}
        className={cn("hidden h-auto w-full dark:block", className)}
        height={height}
        sizes={sizes}
        src={darkSrc}
        width={width}
      />
    </>
  );
}

export function PhoneFrame({
  children,
  className,
}: {
  readonly children: ReactNode;
  readonly className?: string;
}) {
  return (
    <div
      className={cn(
        "overflow-hidden rounded-[2.25rem] border border-foreground/15 bg-black p-[6px] shadow-[0_24px_60px_-16px_rgba(0,0,0,0.38)] ring-1 ring-white/10 dark:border-white/15 dark:shadow-[0_28px_72px_-14px_rgba(0,0,0,0.8)]",
        className,
      )}
    >
      <div className="overflow-hidden rounded-[1.9rem] bg-background">{children}</div>
    </div>
  );
}

export function IpadFrame({
  children,
  className,
}: {
  readonly children: ReactNode;
  readonly className?: string;
}) {
  return (
    <div
      className={cn(
        "overflow-hidden rounded-[2rem] border border-foreground/15 bg-[#121216] p-2.5 shadow-[0_32px_90px_-24px_rgba(0,0,0,0.42)] ring-1 ring-white/10 sm:rounded-[2.4rem] sm:p-3.5 dark:border-white/15 dark:shadow-[0_36px_100px_-20px_rgba(0,0,0,0.85)]",
        className,
      )}
    >
      <div className="overflow-hidden rounded-[1.35rem] bg-background sm:rounded-[1.6rem]">{children}</div>
    </div>
  );
}

export function MacWindowFrame({
  children,
  className,
}: {
  readonly children: ReactNode;
  readonly className?: string;
}) {
  return (
    <div
      className={cn(
        "overflow-hidden rounded-2xl border border-foreground/12 bg-surface-elevated shadow-[0_30px_80px_-24px_rgba(0,0,0,0.34)] ring-1 ring-black/5 dark:border-white/14 dark:shadow-[0_36px_90px_-20px_rgba(0,0,0,0.82)] dark:ring-white/8",
        className,
      )}
    >
      {children}
    </div>
  );
}
