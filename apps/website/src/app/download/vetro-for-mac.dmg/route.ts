import { loadNewestMacRelease } from "@/lib/mac-release";
import { dmgUrl } from "@/lib/site";

export const dynamic = "force-static";
export const revalidate = 300;

export async function GET(): Promise<Response> {
  const release = await loadNewestMacRelease();
  return new Response(null, { status: 307, headers: { Location: dmgUrl(release.version) } });
}
