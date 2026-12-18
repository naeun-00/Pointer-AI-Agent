import { z } from "zod";

/** Limits keep requests small and bound what page text can reach the model. */
export const MAX_TEXT = 1500;
export const MAX_SIGNALS = 12;

const text = z.string().max(MAX_TEXT);

/**
 * One behavioral signal detected by the extension.
 * - dwell: the cursor rested on a block of text
 * - repeated_selection: the same passage was dragged/selected several times
 * - compare: the cursor/selection alternated between two passages on the page
 * - tab_compare: the user switched back and forth between two tabs
 * - repeated_edit: the user rewrote the same text field several times
 */
export const SignalSchema = z.discriminatedUnion("type", [
  z.object({
    type: z.literal("dwell"),
    text,
    durationMs: z.number().int().nonnegative(),
  }),
  z.object({
    type: z.literal("repeated_selection"),
    text,
    count: z.number().int().positive(),
  }),
  z.object({
    type: z.literal("compare"),
    a: text,
    b: text,
    switches: z.number().int().positive(),
  }),
  z.object({
    type: z.literal("tab_compare"),
    a: z.object({ title: z.string().max(300), excerpt: text.optional() }),
    b: z.object({ title: z.string().max(300), excerpt: text.optional() }),
    switches: z.number().int().positive(),
  }),
  z.object({
    type: z.literal("repeated_edit"),
    versions: z.array(text).min(2).max(6),
    fieldLabel: z.string().max(200).optional(),
  }),
]);
export type Signal = z.infer<typeof SignalSchema>;

export const InferRequestSchema = z.object({
  page: z.object({
    /** origin + path only; the extension strips query strings and fragments */
    url: z.string().max(500),
    title: z.string().max(300),
    lang: z.string().max(20).optional(),
  }),
  /** UI language for the bubble, e.g. "ko" */
  locale: z.string().max(20).default("ko"),
  signals: z.array(SignalSchema).min(1).max(MAX_SIGNALS),
});
export type InferRequest = z.infer<typeof InferRequestSchema>;

/** What Claude returns, enforced with structured outputs. */
export const InferenceSchema = z.object({
  show: z
    .boolean()
    .describe("true only when a short, genuinely useful nudge is warranted"),
  intent: z
    .string()
    .describe("One sentence: what the user seems to be trying to figure out"),
  kind: z.enum(["compare", "rephrase", "explain", "related", "none"]),
  title: z.string().describe("Bubble headline, at most ~20 characters"),
  body: z.string().describe("Bubble text, at most 3 short sentences"),
  suggestions: z
    .array(z.string())
    .describe("For rephrase: up to 3 alternative wordings. Otherwise empty."),
});
export type Inference = z.infer<typeof InferenceSchema>;

export const SILENT: Inference = {
  show: false,
  intent: "",
  kind: "none",
  title: "",
  body: "",
  suggestions: [],
};

/** A question the user typed into the bubble, with what led to it. */
export const AskRequestSchema = InferRequestSchema.extend({
  bubble: z.object({
    kind: z.string().max(20),
    title: z.string().max(200),
    body: z.string().max(MAX_TEXT),
    suggestions: z.array(z.string().max(500)).max(3).default([]),
  }),
  /** Earlier questions and answers in this bubble, oldest first. */
  history: z
    .array(z.object({ question: z.string().max(500), answer: z.string().max(MAX_TEXT) }))
    .max(6)
    .default([]),
  question: z.string().trim().min(1).max(500),
});
export type AskRequest = z.infer<typeof AskRequestSchema>;

export const AnswerSchema = z.object({
  answer: z.string().describe("The reply shown under the question, at most 4 short sentences"),
});
export type Answer = z.infer<typeof AnswerSchema>;
