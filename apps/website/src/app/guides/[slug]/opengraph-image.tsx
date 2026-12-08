import { guideBySlug } from "@/lib/guides";
import { openGraphImage, ogContentType, ogSize } from "@/lib/og-card";

export const alt = "Vetro for Mac guide";
export const size = ogSize;
export const contentType = ogContentType;

export default async function GuideOpenGraphImage({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const guide = guideBySlug(slug);
  return openGraphImage(guide?.title ?? "Vetro guides", "Vetro for Mac");
}
