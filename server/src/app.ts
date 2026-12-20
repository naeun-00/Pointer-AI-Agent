import { createHash, timingSafeEqual } from "node:crypto";
import Anthropic from "@anthropic-ai/sdk";
import express, { type NextFunction, type Request, type Response } from "express";
import type { Config } from "./config.js";
import { answerQuestion, inferIntent, type ParseClient } from "./infer.js";
import { RateLimiter } from "./rateLimit.js";
import { AskRequestSchema, InferRequestSchema, SILENT } from "./schema.js";

function digest(s: string): Buffer {
  return createHash("sha256").update(s).digest();
}

/** Constant-time lookup so token checks don't leak timing. */
function findToken(tokens: Set<string>, candidate: string): string | undefined {
  const c = digest(candidate);
  let match: string | undefined;
  for (const t of tokens) if (timingSafeEqual(digest(t), c)) match = t;
  return match;
}

export function createApp(config: Config, messages: ParseClient) {
  const app = express();
  const limiter = new RateLimiter(config.rateLimitPerMinute);

  app.disable("x-powered-by");
  app.use(express.json({ limit: "48kb" }));

  // CORS: only the configured extension origin(s). The extension's service worker
  // makes the call, so most requests carry a chrome-extension:// origin.
  app.use((req: Request, res: Response, next: NextFunction) => {
    const origin = req.headers.origin;
    if (origin && config.allowedOrigins.has(origin)) {
      res.setHeader("Access-Control-Allow-Origin", origin);
      res.setHeader("Vary", "Origin");
      res.setHeader("Access-Control-Allow-Headers", "authorization, content-type");
      res.setHeader("Access-Control-Allow-Methods", "POST, GET, OPTIONS");
    } else if (origin) {
      res.status(403).json({ error: "origin_not_allowed" });
      return;
    }
    if (req.method === "OPTIONS") {
      res.sendStatus(204);
      return;
    }
    next();
  });

  app.get("/healthz", (_req, res) => {
    res.json({ ok: true });
  });

  /** Checks the client token and the rate limit; answers the request itself when either fails. */
  function admit(req: Request, res: Response): boolean {
    const auth = req.headers.authorization ?? "";
    const token = auth.startsWith("Bearer ")
      ? findToken(config.clientTokens, auth.slice(7))
      : undefined;
    if (!token) {
      res.status(401).json({ error: "unauthorized" });
      return false;
    }
    const retryAfter = limiter.hit(token);
    if (retryAfter > 0) {
      res.setHeader("Retry-After", String(retryAfter));
      res.status(429).json({ error: "rate_limited" });
      return false;
    }
    return true;
  }

  app.post("/v1/infer", async (req: Request, res: Response) => {
    if (!admit(req, res)) return;

    const parsed = InferRequestSchema.safeParse(req.body);
    if (!parsed.success) {
      res.status(400).json({ error: "invalid_request", issues: parsed.error.issues.length });
      return;
    }

    const started = Date.now();
    try {
      const result = await inferIntent(messages, parsed.data, {
        model: config.model,
        effort: config.effort,
        timeoutMs: config.requestTimeoutMs,
      });
      // Log only metadata, never page text.
      console.log(
        JSON.stringify({
          evt: "infer",
          ms: Date.now() - started,
          signals: parsed.data.signals.map((s) => s.type),
          show: result.show,
          kind: result.kind,
        }),
      );
      res.json(result);
    } catch (err) {
      if (err instanceof Anthropic.RateLimitError) {
        res.status(503).json({ error: "upstream_busy" });
      } else if (err instanceof Anthropic.APIError) {
        console.error(JSON.stringify({ evt: "infer_error", status: err.status }));
        res.status(502).json({ error: "upstream_error" });
      } else {
        console.error(JSON.stringify({ evt: "infer_error", message: String(err) }));
        res.status(500).json({ error: "internal_error", fallback: SILENT });
      }
    }
  });

  app.post("/v1/ask", async (req: Request, res: Response) => {
    if (!admit(req, res)) return;
    const parsed = AskRequestSchema.safeParse(req.body);
    if (!parsed.success) {
      res.status(400).json({ error: "invalid_request", issues: parsed.error.issues.length });
      return;
    }
    const started = Date.now();
    try {
      const answer = await answerQuestion(messages, parsed.data, {
        model: config.model,
        effort: config.effort,
        timeoutMs: config.requestTimeoutMs,
      });
      // Log only metadata, never the question or page text.
      console.log(JSON.stringify({ evt: "ask", ms: Date.now() - started, answered: answer !== null }));
      if (answer === null) {
        res.status(422).json({ error: "no_answer" });
        return;
      }
      res.json({ answer });
    } catch (err) {
      if (err instanceof Anthropic.RateLimitError) {
        res.status(503).json({ error: "upstream_busy" });
      } else if (err instanceof Anthropic.APIError) {
        console.error(JSON.stringify({ evt: "ask_error", status: err.status }));
        res.status(502).json({ error: "upstream_error" });
      } else {
        console.error(JSON.stringify({ evt: "ask_error", message: String(err) }));
        res.status(500).json({ error: "internal_error" });
      }
    }
  });

  return app;
}
