import { openGraphImage, ogContentType, ogSize } from "@/lib/og-card";

export const alt = "What's new in Vetro | Vetro for Mac";
export const size = ogSize;
export const contentType = ogContentType;

export default function ChangelogOpenGraphImage() {
  return openGraphImage("What's new in Vetro", "What each public version changed, in plain words.");
}
