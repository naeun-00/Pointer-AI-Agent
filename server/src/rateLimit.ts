/**
 * Fixed-window rate limiter keyed by client token.
 * In-memory: fine for a single instance. For several instances, swap in Redis.
 */
export class RateLimiter {
  private windows = new Map<string, { start: number; count: number }>();

  constructor(
    private readonly limit: number,
    private readonly windowMs = 60_000,
    private readonly now: () => number = Date.now,
  ) {}

  /** Returns 0 when allowed, otherwise the seconds until the window resets. */
  hit(key: string): number {
    const t = this.now();
    const w = this.windows.get(key);
    if (!w || t - w.start >= this.windowMs) {
      this.windows.set(key, { start: t, count: 1 });
      return 0;
    }
    if (w.count < this.limit) {
      w.count++;
      return 0;
    }
    return Math.ceil((w.start + this.windowMs - t) / 1000);
  }
}
