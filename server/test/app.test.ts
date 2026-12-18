import request from "supertest";
import { describe, expect, it, vi } from "vitest";
import { createApp } from "../src/app.js";
import type { Config } from "../src/config.js";
import { buildUserMessage, type ParseClient } from "../src/infer.js";
import { RateLimiter } from "../src/rateLimit.js";
import type { InferRequest } from "../src/schema.js";

const config: Config = {
  port: 0,
  clientTokens: new Set(["test-token"]),
  allowedOrigins: new Set(["chrome-extension://abc"]),
  model: "claude-opus-5-5",
  effort: "low",
  rateLimitPerMinute: 2,
  requestTimeoutMs: 1000,
};

const body: InferRequest = {
  page: { url: "https://example.com/a", title: "Example" },
  locale: "ko",
  signals: [
    { type: "compare", a: "요금제 A: 월 9,900원", b: "요금제 B: 월 14,900원, 데이터 무제한", switches: 4 },
  ],
};

function fakeClient(result: unknown, stop_reason = "end_turn") {
  const parse = vi.fn().mockResolvedValue({ stop_reason, parsed_output: result });
  return { client: { parse } as unknown as ParseClient, parse };
}

const shown = {
  show: true,
  intent: "두 요금제 중 무엇이 나은지 비교 중",
  kind: "compare",
  title: "핵심 차이",
  body: "B는 5,000원 더 비싸지만 데이터가 무제한이에요.",
  suggestions: [],
};

describe("POST /v1/infer", () => {
  it("rejects requests without a valid token", async () => {
    const { client, parse } = fakeClient(shown);
    const app = createApp(config, client);
    await request(app).post("/v1/infer").send(body).expect(401);
    await request(app).post("/v1/infer").set("Authorization", "Bearer nope").send(body).expect(401);
    expect(parse).not.toHaveBeenCalled();
  });

  it("rejects browser origins that are not allowed", async () => {
    const { client } = fakeClient(shown);
    await request(createApp(config, client))
      .post("/v1/infer")
      .set("Origin", "https://evil.example")
      .set("Authorization", "Bearer test-token")
      .send(body)
      .expect(403);
  });

  it("validates the body", async () => {
    const { client } = fakeClient(shown);
    await request(createApp(config, client))
      .post("/v1/infer")
      .set("Authorization", "Bearer test-token")
      .send({ page: { url: "x", title: "y" }, signals: [] })
      .expect(400);
  });

  it("returns the model's inference and sends the expected request", async () => {
    const { client, parse } = fakeClient(shown);
    const res = await request(createApp(config, client))
      .post("/v1/infer")
      .set("Origin", "chrome-extension://abc")
      .set("Authorization", "Bearer test-token")
      .send(body)
      .expect(200);
    expect(res.body).toEqual(shown);
    expect(res.headers["access-control-allow-origin"]).toBe("chrome-extension://abc");
    const params = parse.mock.calls[0][0];
    expect(params.model).toBe("claude-opus-5-5");
    expect(params.output_config.effort).toBe("low");
    expect(params.fallbacks).toBe("default");
    expect(params.messages[0].content).toContain("요금제 B");
  });

  it("stays silent on refusal or when the model chooses not to show", async () => {
    for (const [result, stop] of [
      [shown, "refusal"],
      [{ ...shown, show: false }, "end_turn"],
      [null, "end_turn"],
    ] as const) {
      const { client } = fakeClient(result, stop);
      const res = await request(createApp(config, client))
        .post("/v1/infer")
        .set("Authorization", "Bearer test-token")
        .send(body)
        .expect(200);
      expect(res.body.show).toBe(false);
    }
  });

  it("rate limits per token", async () => {
    const { client } = fakeClient(shown);
    const app = createApp(config, client);
    const send = () =>
      request(app).post("/v1/infer").set("Authorization", "Bearer test-token").send(body);
    await send().expect(200);
    await send().expect(200);
    const res = await send().expect(429);
    expect(Number(res.headers["retry-after"])).toBeGreaterThan(0);
  });
});

describe("buildUserMessage", () => {
  it("wraps page text as data and keeps versions in order", () => {
    const msg = buildUserMessage({
      ...body,
      signals: [{ type: "repeated_edit", versions: ["첫 문장", "둘째 문장", "셋째 문장"] }],
    });
    expect(msg).toContain("v1: <page_content>첫 문장</page_content>");
    expect(msg.indexOf("v1:")).toBeLessThan(msg.indexOf("v3:"));
  });
});

describe("RateLimiter", () => {
  it("resets after the window", () => {
    let t = 0;
    const rl = new RateLimiter(1, 1000, () => t);
    expect(rl.hit("k")).toBe(0);
    expect(rl.hit("k")).toBeGreaterThan(0);
    t = 1000;
    expect(rl.hit("k")).toBe(0);
  });
});

describe("POST /v1/ask", () => {
  const ask = {
    ...body,
    bubble: { kind: "compare", title: "핵심 차이", body: "B는 5,000원 더 비싸지만 데이터가 무제한이에요.", suggestions: [] },
    history: [],
    question: "그럼 한 달에 데이터 20GB 쓰면 뭐가 나아?",
  };

  it("needs a token and a question", async () => {
    const { client, parse } = fakeClient({ answer: "B가 나아요." });
    const app = createApp(config, client);
    await request(app).post("/v1/ask").send(ask).expect(401);
    await request(app).post("/v1/ask").set("Authorization", "Bearer test-token").send({ ...ask, question: "  " }).expect(400);
    expect(parse).not.toHaveBeenCalled();
  });

  it("answers with the bubble and the question in context", async () => {
    const { client, parse } = fakeClient({ answer: "20GB면 B가 나아요." });
    const res = await request(createApp(config, client))
      .post("/v1/ask")
      .set("Authorization", "Bearer test-token")
      .send(ask)
      .expect(200);
    expect(res.body).toEqual({ answer: "20GB면 B가 나아요." });
    const content = parse.mock.calls[0][0].messages[0].content as string;
    expect(content).toContain("핵심 차이");
    expect(content).toContain("20GB");
  });

  it("says so when the model declines", async () => {
    const { client } = fakeClient({ answer: "" }, "refusal");
    await request(createApp(config, client))
      .post("/v1/ask")
      .set("Authorization", "Bearer test-token")
      .send(ask)
      .expect(422);
  });
});
