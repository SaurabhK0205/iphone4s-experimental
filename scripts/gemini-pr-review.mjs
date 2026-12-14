#!/usr/bin/env node
/**
 * Full-context Pull Request Auditor (Primary: Google AI Studio Gemini, 1M context).
 * Falls back cleanly to OpenRouter :free, Groq, or SambaNova on 429/5xx.
 */

import {
  buildStackSpecificGuidance,
  extractVerdict,
  fetchChangedFiles,
  fetchPrDiffChunks,
  formatChunkPrompt,
  postCommentWithRetry,
  runOpenAICompatibleCascade,
  stripThinkBlocks,
} from './pr-review-router.mjs';

const GEMINI_API_KEY = process.env.GEMINI_API_KEY;
const OPENROUTER_API_KEY = process.env.OPENROUTER_API_KEY;
const GROQ_API_KEY = process.env.GROQ_API_KEY;
const SAMBANOVA_API_KEY = process.env.SAMBANOVA_API_KEY;
const GITHUB_TOKEN = process.env.GITHUB_TOKEN;
const PR_NUMBER = process.env.PR_NUMBER;
const REPO = process.env.GITHUB_REPOSITORY;
const BASE_REF = process.env.GITHUB_BASE_REF || 'main';

if (!GEMINI_API_KEY && !OPENROUTER_API_KEY && !GROQ_API_KEY && !SAMBANOVA_API_KEY) {
  console.error('Error: No AI reviewer keys configured.');
  process.exit(1);
}

if (!GITHUB_TOKEN || !PR_NUMBER || !REPO) {
  console.error('Missing required GitHub environment variables (GITHUB_TOKEN, PR_NUMBER, GITHUB_REPOSITORY).');
  process.exit(1);
}

const MAX_DIFF_CHARS = 300000;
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

console.log(`Auditing ${chunks.length} diff chunk(s), each within ${MAX_DIFF_CHARS} characters.`);

const changedFiles = await fetchChangedFiles({ repo: REPO, prNumber: PR_NUMBER, baseRef: BASE_REF, githubToken: GITHUB_TOKEN });
const stackGuidance = buildStackSpecificGuidance(changedFiles);

const systemPrompt = `You are a Senior Staff Software Engineer and Embedded Systems Security Auditor performing an automated PR code review on "PhysicalAgent" (iPhone 4S / iOS 6.1.3 ARMv7 desk companion + Cloudflare Workers edge).

REPOSITORY ARCHITECTURE CONTEXT:
- Fork PR Protection: Untrusted fork PRs use 'pull_request_target' gated by 'safe-to-test' label and check out 'base.ref'.
- Multi-Model Audit Sequencing: 'nemotron_review' is the active CI gate; this Gemini auditor is reserved for manual runs to preserve quota for the live TARS companion.
- Diff Limit: Large diffs are split into per-file chunks of at most ${MAX_DIFF_CHARS} characters. Every chunk must receive a usable review; any unreviewed chunk fails closed.
${stackGuidance}
AUDIT CHECKLIST & SEVERITY RULES:
1. CI/CD & GITHUB ACTIONS SECURITY: Least-privilege permissions, no unquoted \${{ github.event... }} shell injection.
2. LOGIC, PARSER & EDGE-CASE ROBUSTNESS: Explicit timeouts, exponential backoffs on 429/5xx, single unambiguous verdict line.
3. EMBEDDED & EDGE INVARIANTS: 60 FPS CALayer animations, < 50MB process RAM on 512MB device, non-blocking BSD sockets, camera auto-stop; Cloudflare Workers statelessness.
4. ZERO AI SLOP: Reject ONLY literal Unicode em-dash (U+2014) or en-dash (U+2013) characters in '+' lines. Standard ASCII hyphens (-) and the English word "em-dash" or Unicode escape sequences are NOT violations.

DECISION PROTOCOL:
- If genuine bugs, security flaws, unhandled edge cases, or literal em-dash violations exist:
  **Verdict**: REQUEST_CHANGES
- If all checks pass and zero defects exist:
  **Verdict**: APPROVE

OUTPUT FORMAT:
Output MUST contain exactly ONE line specifying the verdict:
**Verdict**: APPROVE
or
**Verdict**: REQUEST_CHANGES

Followed by:
#### Audit Findings
(Enumerate genuine flaws with file path, line number, bug description, and suggested fix. If clean, state "No critical issues detected. Production standards satisfied.")

#### Production Invariants Check
- [x or ] CI/CD Workflow Security & Least Privilege
- [x or ] Fail-Closed Robustness & Logic Edge Cases
- [x or ] Anti-AI-slop & Zero Em-Dashes
- [x or ] Hardware & Concurrency Safety`;

async function tryGeminiModels(userPrompt) {
  if (!GEMINI_API_KEY) return { reviewBody: null, verdict: null, lastError: 'GEMINI_API_KEY missing' };
  const candidateModels = [
    'gemini-2.5-flash',
    'gemini-flash-lite-latest',
    'gemini-flash-latest',
  ];
  let lastError = null;

  for (const modelName of candidateModels) {
    const url = `https://generativelanguage.googleapis.com/v1beta/models/${modelName}:generateContent?key=${GEMINI_API_KEY}`;
    console.log(`Sending PR #${PR_NUMBER} diff to Gemini API (${modelName})...`);
    try {
      const response = await fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        signal: AbortSignal.timeout(180000),
        body: JSON.stringify({
          contents: [{ role: 'user', parts: [{ text: `${systemPrompt}\n\n${userPrompt}` }] }],
          generationConfig: {
            temperature: 0.1,
            maxOutputTokens: 12288,
          },
        }),
      });

      if (!response.ok) {
        const errorText = await response.text();
        console.warn(`Gemini API error (${modelName}, HTTP ${response.status}):`, errorText.slice(0, 300));
        lastError = errorText;
        continue;
      }

      const data = await response.json();
      const candidate = data?.candidates?.[0];
      if (candidate?.finishReason === 'MAX_TOKENS') {
        lastError = `Output truncated at maxOutputTokens from ${modelName}`;
        console.warn(`Gemini model ${modelName} hit maxOutputTokens; trying next model.`);
        continue;
      }
      const parts = candidate?.content?.parts || [];
      const candidateText = stripThinkBlocks(
        parts
          .filter((p) => !p?.thought && typeof p?.text === 'string')
          .map((p) => p.text)
          .join('\n')
      );
      if (!candidateText) {
        lastError = `Empty response from ${modelName}`;
        continue;
      }
      const { verdict } = extractVerdict(candidateText);
      if (!verdict) {
        console.warn(`Gemini model ${modelName} returned no valid verdict; trying next model.`);
        lastError = `No valid verdict from ${modelName}`;
        continue;
      }
      return { reviewBody: candidateText, provider: `Gemini (${modelName})`, verdict };
    } catch (err) {
      lastError = err?.message || String(err);
      console.warn(`Gemini model ${modelName} failed:`, lastError);
    }
  }
  return { reviewBody: null, provider: null, verdict: null, lastError };
}

const fallbackProviders = [
  ...(OPENROUTER_API_KEY ? [
    {
      name: 'OpenRouter Free Pool',
      url: 'https://openrouter.ai/api/v1/chat/completions',
      apiKey: OPENROUTER_API_KEY,
      models: [
        'particle-ai/particle-1:free',
        'nvidia/nemotron-3-ultra-550b-a55b:free',
        'baidu/ernie-5.5-flash-preview:free',
        'recursive/flint-latest:free',
      ],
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
      extraHeaders: { 'User-Agent': 'PhysicalAgent-CI/1.0' },
    },
  ] : []),
  ...(SAMBANOVA_API_KEY ? [
    {
      name: 'SambaNova',
      url: 'https://api.sambanova.ai/v1/chat/completions',
      apiKey: SAMBANOVA_API_KEY,
      model: 'gpt-oss-120b',
    },
  ] : []),
];

const chunkReviews = [];
const failures = [];

for (const [index, chunk] of chunks.entries()) {
  const part = `${index + 1}/${chunks.length}`;
  const userPrompt = formatChunkPrompt({ prNumber: PR_NUMBER, index: index + 1, total: chunks.length, chunk });
  let result = await tryGeminiModels(userPrompt);

  if ((!result.reviewBody || !result.verdict) && fallbackProviders.length > 0) {
    result = await runOpenAICompatibleCascade({ providers: fallbackProviders, systemPrompt, userPrompt });
  }

  if (!result.reviewBody || !result.verdict) {
    failures.push(`part ${part}: ${result.lastError || 'no usable review'}`);
    console.error(`Gemini Code Auditor produced no usable review for ${part}.`);
    continue;
  }

  chunkReviews.push({ part, verdict: result.verdict, provider: result.provider });
  const posted = await postCommentWithRetry({
    repo: REPO,
    prNumber: PR_NUMBER,
    githubToken: GITHUB_TOKEN,
    body: result.reviewBody,
  });
  if (!posted) {
    console.error(`Failed to post review comment for part ${part} to PR #${PR_NUMBER}.`);
    process.exit(1);
  }
}

const rejected = chunkReviews.filter((review) => review.verdict !== 'APPROVE');
const complete = failures.length === 0 && chunkReviews.length === chunks.length;
const verdict = complete && rejected.length === 0 ? 'APPROVE' : 'REQUEST_CHANGES';
const summaryBody = `**Verdict**: ${verdict}\n\n#### Gemini Code Audit Summary\nReviewed ${chunkReviews.length}/${chunks.length} diff chunks. ${failures.length ? `Unreviewed chunks: ${failures.join('; ')}.` : 'All chunks reviewed.'}${rejected.length ? ` Rejecting chunks: ${rejected.map((r) => r.part).join(', ')}.` : ''}`;

await postCommentWithRetry({ repo: REPO, prNumber: PR_NUMBER, githubToken: GITHUB_TOKEN, body: summaryBody });

if (verdict !== 'APPROVE') {
  console.error(`Gemini Code Auditor gated PR #${PR_NUMBER}: ${failures.length} unreviewed chunk(s), ${rejected.length} rejecting chunk(s).`);
  process.exit(1);
}

console.log(`Gemini Code Auditor approved all ${chunks.length} diff chunk(s) for PR #${PR_NUMBER}.`);
process.exit(0);
