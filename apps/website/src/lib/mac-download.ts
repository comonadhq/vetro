export function startsMacDownload({
  userAgent,
  maxTouchPoints,
}: {
  readonly userAgent: string;
  readonly maxTouchPoints: number;
}): boolean {
  return userAgent.includes("Macintosh") && maxTouchPoints === 0;
}
