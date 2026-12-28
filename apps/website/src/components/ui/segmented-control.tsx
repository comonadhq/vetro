"use client";

import {
  SegmentedControl as UiSegmentedControl,
  SegmentedControlIndicator as UiSegmentedControlIndicator,
  SegmentedControlItem as UiSegmentedControlItem,
} from "@ui-sdk/react/segmented-control";
import type { ComponentProps, ReactNode } from "react";

import { cn } from "@/lib/utils";

function SegmentedControl<T extends string = string>({
  className,
  ...props
}: Omit<ComponentProps<typeof UiSegmentedControl<T>>, "className"> & { readonly className?: string }) {
  return (
    <UiSegmentedControl
      className={cn(
        "relative inline-flex w-full flex-wrap items-center rounded-xl border border-border bg-background p-1 sm:w-auto sm:flex-nowrap",
        className,
      )}
      {...props}
    />
  );
}

function SegmentedControlIndicator({ className }: { readonly className?: string }) {
  return (
    <UiSegmentedControlIndicator
      className={cn("pointer-events-none z-0 rounded-[9px] bg-foreground", className)}
    />
  );
}

function SegmentedControlItem({
  className,
  children,
  ...props
}: Omit<ComponentProps<typeof UiSegmentedControlItem>, "className" | "children"> & {
  readonly className?: string;
  readonly children?: ReactNode;
}) {
  return (
    <UiSegmentedControlItem
      className={cn(
        "relative z-10 inline-flex h-9 flex-1 cursor-pointer items-center justify-center rounded-[9px] px-3 text-xs font-medium whitespace-nowrap text-muted-foreground transition-colors duration-180 hover:text-foreground data-checked:text-background sm:flex-initial sm:px-3.5 sm:text-sm",
        className,
      )}
      {...props}
    >
      {children}
    </UiSegmentedControlItem>
  );
}

export { SegmentedControl, SegmentedControlIndicator, SegmentedControlItem };
