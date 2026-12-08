import { openGraphImage, ogContentType, ogSize } from "@/lib/og-card";

export const alt = "Mac remote control guides | Vetro for Mac";
export const size = ogSize;
export const contentType = ogContentType;

export default function GuidesOpenGraphImage() {
  return openGraphImage("Mac remote control guides", "Install, pair, and reach your Mac from iPhone or iPad.");
}
