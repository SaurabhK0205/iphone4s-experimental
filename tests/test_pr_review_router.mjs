import test from "node:test";
import assert from "node:assert/strict";

import {
  buildStackSpecificGuidance,
  callOpenAICompatibleStream,
  extractVerdict,
  runOpenAICompatibleCascade,
  stripThinkBlocks,
} from "../scripts/pr-review-router.mjs";

test("stripThinkBlocks removes <think>...</think> and trailing unclosed <think>", () => {
  const input = "<think>internal reasoning</think>\n**Verdict**: APPROVE\nAll good.";
  assert.equal(stripThinkBlocks(input), "**Verdict**: APPROVE\nAll good.");

  const unclosed = "**Verdict**: APPROVE\n<think>cut off";
  assert.equal(stripThinkBlocks(unclosed), "**Verdict**: APPROVE");
});

test("buildStackSpecificGuidance routes by Objective-C, Workers JS, and test extensions", () => {
  const msg = buildStackSpecificGuidance([
    "PhysicalAgent/main.m",
    "cloudflare-edge/src/index.js",
    "tests/test_cloudflare_edge.mjs",
  ]);
  assert.match(msg, /Objective-C \/ C/);
  assert.match(msg, /Cloudflare Workers/);
  assert.match(msg, /Python & Node Tests/);
  assert.equal(buildStackSpecificGuidance(["README.md"]), "");
});

test("extractVerdict enforces single unambiguous verdict", () => {
  assert.deepEqual(extractVerdict("**Verdict**: APPROVE"), { verdict: "APPROVE", reason: null });
  assert.deepEqual(extractVerdict("**Verdict**: REQUEST_CHANGES"), { verdict: "REQUEST_CHANGES", reason: null });
  assert.equal(extractVerdict("No verdict here").verdict, null);
  assert.equal(extractVerdict("**Verdict**: APPROVE\n**Verdict**: REQUEST_CHANGES").verdict, null);
});

test("callOpenAICompatibleStream parses SSE chunks, strips <think>, and falls back to reasoning_content", async () => {
  const originalFetch = globalThis.fetch;
  try {
    const encoder = new TextEncoder();
    const ssePayload = [
      'data: {"choices":[{"delta":{"content":"<think>scratchpad</think>"}}]}\n\n',
      'data: {"choices":[{"delta":{"content":"**Verdict**: APPROVE\\n"}}]}\n\n',
      'data: {"choices":[{"delta":{"content":"#### Audit Findings\\nClean."}}]}\n\n',
      "data: [DONE]\n\n",
    ].join("");

    globalThis.fetch = async () =>
      new Response(
        new ReadableStream({
          start(controller) {
            controller.enqueue(encoder.encode(ssePayload));
            controller.close();
          },
        }),
        { status: 200 }
      );

    const out = await callOpenAICompatibleStream({
      url: "https://example.test/v1/chat/completions",
      apiKey: "test-key",
      model: "test-model",
      systemPrompt: "sys",
      userPrompt: "usr",
    });
    assert.equal(out, "**Verdict**: APPROVE\n#### Audit Findings\nClean.");

    globalThis.fetch = async () =>
      new Response(
        new ReadableStream({
          start(controller) {
            controller.enqueue(encoder.encode('data: {"choices":[{"delta":{"reasoning_content":"**Verdict**: APPROVE"}}]}\n\ndata: [DONE]\n\n'));
            controller.close();
          },
        }),
        { status: 200 }
      );
    const outReasoning = await callOpenAICompatibleStream({
      url: "https://example.test/v1/chat/completions",
      apiKey: "test-key",
      model: "test-model",
      systemPrompt: "sys",
      userPrompt: "usr",
    });
    assert.equal(outReasoning, "**Verdict**: APPROVE");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("runOpenAICompatibleCascade fails over on HTTP 429 to next provider", async () => {
  const originalFetch = globalThis.fetch;
  const called = [];
  try {
    globalThis.fetch = async (url) => {
      called.push(url);
      if (url.includes("nvidia")) {
        return new Response("rate limited", { status: 429 });
      }
      return new Response(
        JSON.stringify({ choices: [{ message: { content: "**Verdict**: APPROVE\nClean." } }] }),
        { status: 200, headers: { "Content-Type": "application/json" } }
      );
    };

    const res = await runOpenAICompatibleCascade({
      providers: [
        { name: "NVIDIA", url: "https://integrate.api.nvidia.com/v1/chat/completions", apiKey: "k1", model: "m1" },
        { name: "OpenRouter", url: "https://openrouter.ai/api/v1/chat/completions", apiKey: "k2", models: ["p1:free"] },
      ],
      systemPrompt: "sys",
      userPrompt: "usr",
    });
    assert.equal(called.length, 2);
    assert.equal(res.provider, "OpenRouter");
    assert.equal(res.verdict, "APPROVE");
  } finally {
    globalThis.fetch = originalFetch;
  }
});
