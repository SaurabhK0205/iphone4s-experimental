#!/usr/bin/env node
/**
 * Full-context Pull Request Auditor (Primary: Google AI Studio Gemini, 1M context).
 * Falls back cleanly to OpenRouter :free, Groq, or SambaNova on 429/5xx.
 */

import {
  buildStackSpecificGuidance,
  extractVerdict,
  fetchChangedFiles,
  fetchPrDiff,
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
let diff = '';
try {
  diff = await fetchPrDiff({ repo: REPO, prNumber: PR_NUMBER, baseRef: BASE_REF, githubToken: GITHUB_TOKEN, maxDiffChars: MAX_DIFF_CHARS });
} catch (err) {
  console.error('Failed to fetch PR diff:', err.message || err);
  process.exit(1);
}

if (!diff.trim()) {
  console.log('No diff detected against base branch.');
  process.exit(0);
}

if (diff.length > MAX_DIFF_CHARS) {
  const errMsg = `**Verdict**: REQUEST_CHANGES\n\n#### Audit Rejected: Diff Size Exceeded\nThe PR diff (${diff.length} characters) exceeds the maximum allowed audit size (${MAX_DIFF_CHARS} characters).`;
  await postCommentWithRetry({ repo: REPO, prNumber: PR_NUMBER, githubToken: GITHUB_TOKEN, body: errMsg });
  console.error(`Diff size (${diff.length} chars) exceeds MAX_DIFF_CHARS (${MAX_DIFF_CHARS}). Failing closed.`);
  process.exit(1);
}

const changedFiles = await fetchChangedFiles({ repo: REPO, prNumber: PR_NUMBER, baseRef: BASE_REF, githubToken: GITHUB_TOKEN });
const stackGuidance = buildStackSpecificGuidance(changedFiles);

const systemPrompt = `You are a Senior Staff Software Engineer and Embedded Systems Security Auditor performing an automated PR code review on "PhysicalAgent" (iPhone 4S / iOS 6.1.3 ARMv7 desk companion + Cloudflare Workers edge).

REPOSITORY ARCHITECTURE CONTEXT:
- Fork PR Protection: Untrusted fork PRs use 'pull_request_target' gated by 'safe-to-test' label and check out 'base.ref'.
- Multi-Model Audit Sequencing: 'gemini_review' and 'nemotron_review' run in parallel.
- Diff Limit: Diffs exceeding MAX_DIFF_CHARS fail closed immediately.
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

const userPrompt = `--- GIT DIFF FOR PULL REQUEST #${PR_NUMBER} ---\n\n${diff}`;

async function tryGeminiModels() {
  if (!GEMINI_API_KEY) return { reviewBody: null, verdict: null, lastError: 'GEMINI_API_KEY missing' };
  const candidateModels = [
    'gemini-3.8-flash',
    'gemini-flash-latest',
    'gemini-flash-lite-latest',
    'gemini-2.5-flash',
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
      const parts = data?.candidates?.[0]?.content?.parts || [];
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

let result = await tryGeminiModels();

if (!result.reviewBody) {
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
  if (fallbackProviders.length > 0) {
    result = await runOpenAICompatibleCascade({ providers: fallbackProviders, systemPrompt, userPrompt });
  }
}

if (!result.reviewBody) {
  const warnBody = `**Verdict**: COMMENT\n\n#### Gemini Code Auditor Unavailable\nAll configured reviewer models hit transient errors or rate limits (${result.lastError || 'unknown'}). Degrading gracefully without blocking merge.`;
  await postCommentWithRetry({ repo: REPO, prNumber: PR_NUMBER, githubToken: GITHUB_TOKEN, body: warnBody });
  console.warn('All Gemini + fallback providers failed transiently; degrading gracefully.');
  process.exit(0);
}

const posted = await postCommentWithRetry({
  repo: REPO,
  prNumber: PR_NUMBER,
  githubToken: GITHUB_TOKEN,
  body: result.reviewBody,
});

if (!posted) {
  console.error(`Failed to post review comment to PR #${PR_NUMBER}.`);
  process.exit(1);
}

if (result.verdict === 'REQUEST_CHANGES') {
  console.error(`Gemini Code Auditor (${result.provider}) returned REQUEST_CHANGES. Gating PR #${PR_NUMBER}.`);
  process.exit(1);
}

console.log(`Gemini Code Auditor (${result.provider}) passed with ${result.verdict} for PR #${PR_NUMBER}.`);
process.exit(0);
