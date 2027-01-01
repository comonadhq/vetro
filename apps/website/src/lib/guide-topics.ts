import { guideScreens } from "@/lib/guide-screens";

export const guideTopics = [
  {
    title: "Install and pair",
    featured: "pair-iphone-and-mac",
    screen: guideScreens.pairing,
    slugs: ["install-vetro-on-mac", "control-mac-from-iphone", "control-mac-from-ipad", "use-mac-from-another-room"],
  },
  {
    title: "Remote access and troubleshooting",
    featured: "use-mac-when-away",
    screen: guideScreens.connection,
    slugs: ["cant-connect-to-my-mac", "do-i-need-tailscale", "use-mac-without-opening-router-ports"],
  },
  {
    title: "Controls and displays",
    featured: "use-iphone-as-mac-trackpad-and-keyboard",
    screen: guideScreens.trackpad,
    slugs: ["vetro-display-and-windows", "control-mac-mini-without-a-monitor", "mac-audio-files-and-dictation", "connect-codex-or-opencode"],
  },
  {
    title: "Mac power and care",
    featured: "mac-power-and-resources",
    screen: guideScreens.resources,
    slugs: ["clear-caches-and-remove-apps"],
  },
  {
    title: "Privacy and source code",
    featured: "protect-vetro-with-privacy-lock",
    screen: guideScreens.privacy,
    slugs: ["how-vetro-encryption-works", "open-source-remote-control-for-mac", "build-vetro-yourself", "how-to-choose-a-mac-remote-control-app"],
  },
] as const;

export const guideIndexSlugs = guideTopics.flatMap(({ featured, slugs }) => [featured, ...slugs]);
