import { createHmac, randomBytes } from "node:crypto";

export type RateLimitDecision =
  | { readonly allowed: true; readonly remaining: number; readonly resetAtMs: number }
  | { readonly allowed: false; readonly retryAfterSeconds: number; readonly resetAtMs: number };

export type SlidingWindowLimiter = {
  check(key: string, nowMs?: number): RateLimitDecision;
  prune(nowMs?: number): number;
  size(): number;
  reset(): void;
};

export function createSlidingWindowLimiter({
  maxRequests,
  windowMs,
  maxKeys = 4096,
}: {
  readonly maxRequests: number;
  readonly windowMs: number;
  readonly maxKeys?: number;
}): SlidingWindowLimiter {
  const buckets = new Map<string, number[]>();
  const keySalt = randomBytes(32);
  let lastSweepAtMs = 0;

  function hashKey(rawKey: string): string {
    return createHmac("sha256", keySalt).update(rawKey, "utf8").digest("base64url");
  }

  function sweepExpired(nowMs: number): number {
    let removed = 0;
    for (const [hashedKey, stamps] of buckets) {
      const fresh = stamps.filter((stamp) => nowMs - stamp < windowMs);
      if (fresh.length === 0) {
        buckets.delete(hashedKey);
        removed += 1;
      } else if (fresh.length !== stamps.length) {
        buckets.set(hashedKey, fresh);
      }
    }
    lastSweepAtMs = nowMs;
    return removed;
  }

  function evictOverflow(nowMs: number): void {
    if (buckets.size < maxKeys) {
      return;
    }
    sweepExpired(nowMs);
    if (buckets.size < maxKeys) {
      return;
    }
    const oldestKey = buckets.keys().next().value;
    if (oldestKey !== undefined) {
      buckets.delete(oldestKey);
    }
  }

  return {
    check(key: string, nowMs: number = Date.now()): RateLimitDecision {
      if (buckets.size > 0 && (lastSweepAtMs === 0 || nowMs - lastSweepAtMs >= windowMs)) {
        sweepExpired(nowMs);
      }
      const hashedKey = hashKey(key);
      const existing = buckets.get(hashedKey) ?? [];
      const fresh = existing.filter((stamp) => nowMs - stamp < windowMs);
      if (fresh.length >= maxRequests) {
        const oldest = fresh[0] ?? nowMs;
        const resetAtMs = oldest + windowMs;
        const retryAfterSeconds = Math.max(1, Math.ceil((resetAtMs - nowMs) / 1000));
        buckets.set(hashedKey, fresh);
        return { allowed: false, retryAfterSeconds, resetAtMs };
      }
      if (!buckets.has(hashedKey)) {
        evictOverflow(nowMs);
      }
      fresh.push(nowMs);
      buckets.set(hashedKey, fresh);
      return {
        allowed: true,
        remaining: Math.max(0, maxRequests - fresh.length),
        resetAtMs: (fresh[0] ?? nowMs) + windowMs,
      };
    },
    prune(nowMs: number = Date.now()): number {
      return sweepExpired(nowMs);
    },
    size(): number {
      return buckets.size;
    },
    reset(): void {
      buckets.clear();
      lastSweepAtMs = 0;
    },
  };
}
