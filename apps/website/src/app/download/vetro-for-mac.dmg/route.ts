import { loadNewestMacRelease } from "@/lib/mac-release";
import { dmgUrl } from "@/lib/site";

export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";

export async function GET(): Promise<Response> {
  const release = await loadNewestMacRelease();
  return new Response(null, {
    status: 307,
    headers: { Location: dmgUrl(release.version), "Cache-Control": "no-store" },
  });
}
