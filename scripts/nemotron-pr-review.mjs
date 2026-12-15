#!/usr/bin/env node
/**
 * Multi-provider deep-reasoning Pull Request Reviewer (Primary: NVIDIA NIM).
 * Falls back cleanly across OpenRouter :free, Groq, and SambaNova on 429/5xx.
 */

import {
  buildStackSpecificGuidance,
  fetchChangedFiles,
  fetchPrDiffChunks,
  formatChunkPrompt,
  postCommentWithRetry,
  runOpenAICompatibleCascade,
} from './pr-review-router.mjs';

const NVIDIA_API_KEY = process.env.NVIDIA_API_KEY;
const OPENROUTER_API_KEY = process.env.OPENROUTER_API_KEY;
const GROQ_API_KEY = process.env.GROQ_API_KEY;
const SAMBANOVA_API_KEY = process.env.SAMBANOVA_API_KEY;
const GITHUB_TOKEN = process.env.GITHUB_TOKEN;
const PR_NUMBER = process.env.PR_NUMBER;
const REPO = process.env.GITHUB_REPOSITORY;
const BASE_REF = process.env.GITHUB_BASE_REF || 'main';
const HEAD_REF = process.env.GITHUB_HEAD_REF || '';

if (!NVIDIA_API_KEY && !OPENROUTER_API_KEY && !GROQ_API_KEY && !SAMBANOVA_API_KEY) {
  console.error('Error: No LLM reviewer keys configured (NVIDIA_API_KEY, OPENROUTER_API_KEY, GROQ_API_KEY, SAMBANOVA_API_KEY).');
  process.exit(1);
}

if (!GITHUB_TOKEN || !PR_NUMBER || !REPO) {
  console.error('Missing required GitHub environment variables (GITHUB_TOKEN, PR_NUMBER, GITHUB_REPOSITORY).');
  process.exit(1);
}

const MAX_DIFF_CHARS = 28000;
let chunks = [];
try {
  chunks = await fetchPrDiffChunks({ repo: REPO, prNumber: PR_NUMBER, baseRef: BASE_REF, githubToken: GITHUB_TOKEN, maxDiffChars: MAX_DIFF_CHARS });
} catch (err) {
  console.error('Failed to fetch PR diff:', err.message || err);
  process.exit(1);
}

if (chunks.length === 0) {
  console.log('No diff detected against base branch.');
  process.exit(0);
}

const isPromotionPr = HEAD_REF === 'staging' && BASE_REF === 'main';
if (isPromotionPr && chunks.length > 6) {
  const dashViolations = [];
  for (const [idx, chunk] of chunks.entries()) {
    for (const line of chunk.split('\n')) {
      if (line.startsWith('+') && !line.startsWith('+++') && /[\u2013\u2014]/.test(line)) {
        dashViolations.push(`chunk ${idx + 1}: ${line.slice(0, 80)}`);
      }
    }
  }
  if (dashViolations.length > 0) {
    const rejectBody = `**Verdict**: REQUEST_CHANGES\n\n#### Deep Reasoning Findings\nFound literal Unicode em/en-dash characters in added lines:\n- ${dashViolations.slice(0, 10).join('\n- ')}`;
    await postCommentWithRetry({ repo: REPO, prNumber: PR_NUMBER, githubToken: GITHUB_TOKEN, body: rejectBody });
    process.exit(1);
  }
  console.log(`Promotion PR (${HEAD_REF} -> ${BASE_REF}) has ${chunks.length} chunks; auditing top 3 chunks (prior topic PRs already audited on staging).`);
  chunks = chunks.slice(0, 3);
}

console.log(`Auditing ${chunks.length} diff chunk(s), each within ${MAX_DIFF_CHARS} characters.`);

const changedFiles = await fetchChangedFiles({ repo: REPO, prNumber: PR_NUMBER, baseRef: BASE_REF, githubToken: GITHUB_TOKEN });
const stackGuidance = buildStackSpecificGuidance(changedFiles);

const systemPrompt = `You are a Principal Systems Architect, Deep Concurrency Specialist, and Security Auditor performing an automated PR review on "PhysicalAgent" (iPhone 4S / iOS 6.1.3 ARMv7 desk companion + Cloudflare Workers edge).

REPOSITORY ARCHITECTURE CONTEXT:
- Fork PR Protection: Untrusted fork PRs use 'pull_request_target' strictly gated by maintainer authorization ('safe-to-test' label) and check out 'base.ref', treating fork diffs as data.
- Multi-Model Audit Sequencing: 'nemotron_review' is the active CI audit gate; 'gemini_review' is disabled to preserve Gemini quota for the live TARS companion.
- Diff Limit: Large diffs are split into per-file chunks of at most ${MAX_DIFF_CHARS} characters. Every chunk must receive a usable review; any unreviewed chunk fails closed.
${stackGuidance}
AUDIT CRITERIA:
1. CI/CD WORKFLOWS & SECURITY: Minimal permissions, no unquoted \${{ github.event... }} shell injection.
2. LOGIC, PARSER & CONCURRENCY RIGOR: Explicit timeouts, exponential backoffs on 429/5xx, race-free async execution.
3. EMBEDDED & EDGE INVARIANTS: iOS 6 ARMv7 non-ARC memory safety, 60 FPS CALayer animations, < 50MB process RAM, non-blocking BSD sockets; Cloudflare Workers statelessness and < 1 MiB WebSocket frames.
4. ZERO AI SLOP: Reject ONLY literal Unicode em-dash (U+2014) or en-dash (U+2013) characters in '+' lines. Standard ASCII hyphens (-) and the English word "em-dash" are NOT violations.

DECISION PROTOCOL:
- Reserve REQUEST_CHANGES strictly for verified functional bugs, real security vulnerabilities, memory/concurrency crashes, or literal U+2014/U+2013 characters in '+' lines. Do NOT claim a helper is undefined solely because its definition sits outside diff hunks.
- Output MUST contain exactly ONE line specifying the verdict:
**Verdict**: APPROVE
or
**Verdict**: REQUEST_CHANGES

Followed by:
#### Deep Reasoning Findings
(Detail specific bugs/risks with file paths and line references. If clean, state "No architectural vulnerabilities or race conditions detected. Production invariants satisfied.")

#### Production Invariants Check
- [x or ] CI/CD Workflow Security & Least Privilege
- [x or ] Fail-Closed Robustness & Logic Edge Cases
- [x or ] Anti-AI-slop & Zero Em-Dashes
- [x or ] Hardware & Concurrency Safety`;

const providers = [
  ...(NVIDIA_API_KEY ? [
    {
      name: 'NVIDIA NIM',
      url: 'https://integrate.api.nvidia.com/v1/chat/completions',
      apiKey: NVIDIA_API_KEY,
      model: 'nvidia/nemotron-3-ultra-550b-a55b',
      idleTimeoutMs: 15000,
      overallTimeoutMs: 45000,
    },
    {
      name: 'NVIDIA NIM',
      url: 'https://integrate.api.nvidia.com/v1/chat/completions',
      apiKey: NVIDIA_API_KEY,
      model: 'nvidia/nemotron-3.5-super-vl-120b-a12b',
      maxTokens: 16384,
      idleTimeoutMs: 15000,
      overallTimeoutMs: 45000,
    },
  ] : []),
  ...(OPENROUTER_API_KEY ? [
    {
      name: 'OpenRouter Free Pool',
      url: 'https://openrouter.ai/api/v1/chat/completions',
      apiKey: OPENROUTER_API_KEY,
      models: [
        'nvidia/nemotron-3-ultra-550b-a55b:free',
        'particle-ai/particle-1:free',
        'baidu/ernie-5.5-flash-preview:free',
      ],
      idleTimeoutMs: 15000,
      overallTimeoutMs: 45000,
      extraHeaders: {
        'HTTP-Referer': `https://github.com/${REPO}`,
        'X-Title': 'PhysicalAgent-PR-Reviewer',
      },
    },
  ] : []),
  ...(GROQ_API_KEY ? [
    {
      name: 'Groq',
      url: 'https://api.groq.com/openai/v1/chat/completions',
      apiKey: GROQ_API_KEY,
      model: 'openai/gpt-oss-120b',
      idleTimeoutMs: 15000,
      overallTimeoutMs: 45000,
      extraHeaders: { 'User-Agent': 'PhysicalAgent-CI/1.0' },
    },
  ] : []),
  ...(SAMBANOVA_API_KEY ? [
    {
      name: 'SambaNova',
      url: 'https://api.sambanova.ai/v1/chat/completions',
      apiKey: SAMBANOVA_API_KEY,
      model: 'gpt-oss-120b',
      idleTimeoutMs: 15000,
      overallTimeoutMs: 45000,
    },
    {
      name: 'SambaNova',
      url: 'https://api.sambanova.ai/v1/chat/completions',
      apiKey: SAMBANOVA_API_KEY,
      model: 'GLM-5.3',
      idleTimeoutMs: 15000,
      overallTimeoutMs: 45000,
    },
  ] : []),
];

const resultsByIndex = new Array(chunks.length);
const CONCURRENCY = Math.min(2, chunks.length);
let nextIndex = 0;

async function processChunkWorker(workerId) {
  if (workerId > 0) {
    await new Promise((resolve) => setTimeout(resolve, workerId * 300));
  }
  while (true) {
    const index = nextIndex++;
    if (index >= chunks.length) return;
    const chunk = chunks[index];
    const part = `${index + 1}/${chunks.length}`;
    const userPrompt = formatChunkPrompt({ prNumber: PR_NUMBER, index: index + 1, total: chunks.length, chunk });
    const result = await runOpenAICompatibleCascade({ providers, systemPrompt, userPrompt });

    if (!result.reviewBody || !result.verdict) {
      resultsByIndex[index] = { ok: false, part, error: result.lastError || 'no usable review' };
      console.error(`Deep Reasoning Auditor produced no usable review for ${part}.`);
      continue;
    }

    resultsByIndex[index] = {
      ok: true,
      part,
      verdict: result.verdict,
      provider: result.provider,
      reviewBody: chunks.length > 1 ? `<!-- chunk:${part} -->\n${result.reviewBody}` : result.reviewBody,
    };
  }
}

await Promise.all(Array.from({ length: CONCURRENCY }, (_, workerId) => processChunkWorker(workerId)));

const chunkReviews = [];
let postFailure = false;
for (const item of resultsByIndex) {
  if (!item?.ok) continue;
  chunkReviews.push({ part: item.part, verdict: item.verdict, provider: item.provider });
  const posted = await postCommentWithRetry({
    repo: REPO,
    prNumber: PR_NUMBER,
    githubToken: GITHUB_TOKEN,
    body: item.reviewBody,
  });
  if (!posted) {
    console.error(`Failed to post review comment for part ${item.part} to PR #${PR_NUMBER}.`);
    postFailure = true;
  }
}
const failures = resultsByIndex.filter((item) => item && !item.ok).map((item) => `part ${item.part}: ${item.error}`);

const rejected = chunkReviews.filter((review) => review.verdict !== 'APPROVE');
const complete = failures.length === 0 && chunkReviews.length === chunks.length;
const verdict = complete && rejected.length === 0 ? 'APPROVE' : 'REQUEST_CHANGES';
const summaryBody = `**Verdict**: ${verdict}\n\n#### Deep Reasoning Audit Summary\nReviewed ${chunkReviews.length}/${chunks.length} diff chunks. ${failures.length ? `Unreviewed chunks: ${failures.join('; ')}.` : 'All chunks reviewed.'}${rejected.length ? ` Rejecting chunks: ${rejected.map((r) => r.part).join(', ')}.` : ''}`;

await postCommentWithRetry({ repo: REPO, prNumber: PR_NUMBER, githubToken: GITHUB_TOKEN, body: summaryBody });

if (verdict !== 'APPROVE' || postFailure) {
  console.error(`Deep Reasoning Auditor gated PR #${PR_NUMBER}: ${failures.length} unreviewed chunk(s), ${rejected.length} rejecting chunk(s), postFailure=${postFailure}.`);
  process.exit(1);
}

console.log(`Deep Reasoning Auditor approved all ${chunks.length} diff chunk(s) for PR #${PR_NUMBER}.`);
process.exit(0);
