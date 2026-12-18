/**
 * Runtime configuration, read once from environment variables.
 * The Anthropic credential is resolved by the SDK itself (ANTHROPIC_API_KEY etc.)
 * and never leaves this server.
 */
export interface Config {
  port: number;
  /** Tokens the extension sends as `Authorization: Bearer <token>`. */
  clientTokens: Set<string>;
  /** Allowed CORS origins, e.g. chrome-extension://<id>. Empty = deny browser origins. */
  allowedOrigins: Set<string>;
  model: string;
  effort: "low" | "medium" | "high" | "xhigh" | "max";
  /** Requests per minute per client token. */
  rateLimitPerMinute: number;
  requestTimeoutMs: number;
}

function list(value: string | undefined): Set<string> {
  return new Set(
    (value ?? "")
      .split(",")
      .map((s) => s.trim())
      .filter(Boolean),
  );
}

const EFFORTS = ["low", "medium", "high", "xhigh", "max"] as const;

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const clientTokens = list(env.POINTER_CLIENT_TOKENS);
  if (clientTokens.size === 0) {
    throw new Error(
      "POINTER_CLIENT_TOKENS is empty. Set at least one token the extension will send.",
    );
  }
  const effort = (env.POINTER_EFFORT ?? "low") as Config["effort"];
  if (!EFFORTS.includes(effort)) {
    throw new Error(`POINTER_EFFORT must be one of ${EFFORTS.join(", ")}`);
  }
  return {
    port: Number(env.PORT ?? 8787),
    clientTokens,
    allowedOrigins: list(env.POINTER_ALLOWED_ORIGINS),
    model: env.POINTER_MODEL ?? "claude-opus-5-5",
    effort,
    rateLimitPerMinute: Number(env.POINTER_RATE_LIMIT_PER_MINUTE ?? 12),
    requestTimeoutMs: Number(env.POINTER_REQUEST_TIMEOUT_MS ?? 30_000),
  };
}
