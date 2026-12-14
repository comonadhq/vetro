import { fetchAppcastResponse } from "@/lib/appcast";

export const dynamic = "force-dynamic";

export async function GET(): Promise<Response> {
  return fetchAppcastResponse();
}
