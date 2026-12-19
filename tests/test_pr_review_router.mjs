import test from "node:test";
import assert from "node:assert/strict";

import {
  buildStackSpecificGuidance,
  callOpenAICompatibleStream,
  extractVerdict,
  postCommentWithRetry,
  runOpenAICompatibleCascade,
  splitDiffIntoChunks,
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
  assert.deepEqual(extractVerdict("**Verdict**: APPROVE (FOR THIS CHUNK; FINAL VERDICT REQUIRES ALL 11 CHUNKS)"), { verdict: "APPROVE", reason: null });
  assert.deepEqual(extractVerdict("**Verdict**: REQUEST_CHANGES"), { verdict: "REQUEST_CHANGES", reason: null });
  assert.equal(extractVerdict("**Verdict**: APPROVE (or REQUEST_CHANGES)").verdict, null);
  assert.equal(extractVerdict("No verdict here").verdict, null);
  assert.equal(extractVerdict("**Verdict**: APPROVE\n**Verdict**: REQUEST_CHANGES").verdict, null);
});

test("extractVerdict ignores verdict examples inside fenced code blocks", () => {
  const fencedExample = "Template:\n```markdown\n**Verdict**: APPROVE\n```\n**Verdict**: REQUEST_CHANGES";
  assert.deepEqual(extractVerdict(fencedExample), { verdict: "REQUEST_CHANGES", reason: null });
  assert.equal(extractVerdict("```\n**Verdict**: APPROVE\n```").verdict, null);
});

test("splitDiffIntoChunks respects the size limit and keeps every file section", () => {
  const section = (name, size) => `diff --git a/${name} b/${name}\n+${"x".repeat(size)}\n`;
  const diff = `${section("alpha", 12)}${section("beta", 12)}${section("gamma", 12)}`;
  const chunks = splitDiffIntoChunks(diff, 60);
  assert.ok(chunks.length >= 2);
  assert.ok(chunks.every((chunk) => chunk.length <= 60));
  assert.match(chunks.join("\n"), /alpha[\s\S]*\+xxxxxxxxxxxx/);
  assert.match(chunks.join("\n"), /beta[\s\S]*\+xxxxxxxxxxxx/);
  assert.match(chunks.join("\n"), /gamma[\s\S]*\+xxxxxxxxxxxx/);
  assert.deepEqual(splitDiffIntoChunks("", 60), []);

  const longHunkDiff = `diff --git a/big.js b/big.js\n@@ -10,4 +10,4 @@\n+short1\n+${"z".repeat(95)}\n+short2\n`;
  const longChunks = splitDiffIntoChunks(longHunkDiff, 80);
  assert.ok(longChunks.length >= 3);
  assert.ok(longChunks.every((chunk) => chunk.length <= 80));
  assert.ok(longChunks.every((chunk) => chunk.includes("@@ -10,4 +10,4 @@")));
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

function mockSseFetch(chunks) {
  const encoder = new TextEncoder();
  return async () =>
    new Response(
      new ReadableStream({
        start(controller) {
          for (const chunk of chunks) controller.enqueue(encoder.encode(chunk));
          controller.close();
        },
      }),
      { status: 200 }
    );
}

test("callOpenAICompatibleStream stops reading at [DONE]", async () => {
  const originalFetch = globalThis.fetch;
  try {
    globalThis.fetch = mockSseFetch([
      'data: {"choices":[{"delta":{"content":"**Verdict**: APPROVE"},"finish_reason":"stop"}]}\n\n',
      "data: [DONE]\n\n",
      'data: {"choices":[{"delta":{"content":"SHOULD_NOT_APPEAR"}}]}\n\n',
    ]);
    const out = await callOpenAICompatibleStream({ url: "https://example.test", apiKey: "k", model: "m", systemPrompt: "s", userPrompt: "u" });
    assert.equal(out, "**Verdict**: APPROVE");
    assert.doesNotMatch(out, /SHOULD_NOT_APPEAR/);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("callOpenAICompatibleStream rejects an SSE stream without a completion signal", async () => {
  const originalFetch = globalThis.fetch;
  try {
    globalThis.fetch = mockSseFetch([
      'data: {"choices":[{"delta":{"content":"**Verdict**: APPROVE"}}]}\n\n',
    ]);
    await assert.rejects(
      callOpenAICompatibleStream({ url: "https://example.test", apiKey: "k", model: "m", systemPrompt: "s", userPrompt: "u" }),
      /completion signal/
    );
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("callOpenAICompatibleStream rejects provider error frames", async () => {
  const originalFetch = globalThis.fetch;
  try {
    globalThis.fetch = mockSseFetch([
      'data: {"choices":[{"delta":{"content":"**Verdict**: APPROVE"}}]}\n\n',
      'data: {"choices":[{"delta":{},"finish_reason":"error"}]}\n\n',
      "data: [DONE]\n\n",
    ]);
    await assert.rejects(
      callOpenAICompatibleStream({ url: "https://example.test", apiKey: "k", model: "m", systemPrompt: "s", userPrompt: "u" }),
      /unsuccessfully/
    );
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("postCommentWithRetry appends exactly one computed dedup marker", async () => {
  const originalFetch = globalThis.fetch;
  const posts = [];
  try {
    globalThis.fetch = async (_url, options) => {
      posts.push(JSON.parse(options.body).body);
      return new Response("{}", { status: 201 });
    };
    const args = { repo: "owner/repo", prNumber: 42, githubToken: "token", body: "**Verdict**: APPROVE" };
    await postCommentWithRetry(args);
    assert.match(posts[0], /<!-- tars-audit:[0-9a-f]{24} -->/);

    const markedBody = posts[0];
    posts.length = 0;
    await postCommentWithRetry({ ...args, body: markedBody });
    assert.equal((posts[0].match(/tars-audit:/g) || []).length, 1);

    posts.length = 0;
    await postCommentWithRetry({ ...args, body: "**Verdict**: REQUEST_CHANGES" });
    assert.notEqual(posts[0].match(/tars-audit:[0-9a-f]{24}/)?.[0], markedBody.match(/tars-audit:[0-9a-f]{24}/)?.[0]);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
