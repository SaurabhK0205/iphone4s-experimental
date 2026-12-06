#!/usr/bin/env node
/**
 * Multi-provider deep-reasoning Pull Request Reviewer (Primary: NVIDIA NIM).
 * Falls back cleanly across OpenRouter :free, Groq, and SambaNova on 429/5xx.
 */

import {
  buildStackSpecificGuidance,
  fetchChangedFiles,
  fetchPrDiff,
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

if (!NVIDIA_API_KEY && !OPENROUTER_API_KEY && !GROQ_API_KEY && !SAMBANOVA_API_KEY) {
  console.error('Error: No LLM reviewer keys configured (NVIDIA_API_KEY, OPENROUTER_API_KEY, GROQ_API_KEY, SAMBANOVA_API_KEY).');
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

const systemPrompt = `You are a Principal Systems Architect, Deep Concurrency Specialist, and Security Auditor performing an automated PR review on "PhysicalAgent" (iPhone 4S / iOS 6.1.3 ARMv7 desk companion + Cloudflare Workers edge).

REPOSITORY ARCHITECTURE CONTEXT:
- Fork PR Protection: Untrusted fork PRs use 'pull_request_target' strictly gated by maintainer authorization ('safe-to-test' label) and check out 'base.ref', treating fork diffs as data.
- Multi-Model Audit Sequencing: 'gemini_review' and 'nemotron_review' run in parallel as independent gates.
- Diff Limit: Diffs exceeding MAX_DIFF_CHARS fail closed immediately.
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
    },
    {
      name: 'NVIDIA NIM',
      url: 'https://integrate.api.nvidia.com/v1/chat/completions',
      apiKey: NVIDIA_API_KEY,
      model: 'deepseek-ai/deepseek-v4.1-flash',
    },
    {
      name: 'NVIDIA NIM',
      url: 'https://integrate.api.nvidia.com/v1/chat/completions',
      apiKey: NVIDIA_API_KEY,
      model: 'nvidia/nemotron-3.5-super-vl-120b-a12b',
    },
  ] : []),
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
    {
      name: 'Groq',
      url: 'https://api.groq.com/openai/v1/chat/completions',
      apiKey: GROQ_API_KEY,
      model: 'qwen/qwen3.8-27b',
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
    {
      name: 'SambaNova',
      url: 'https://api.sambanova.ai/v1/chat/completions',
      apiKey: SAMBANOVA_API_KEY,
      model: 'GLM-5.3',
    },
  ] : []),
];

const userPrompt = `--- GIT DIFF FOR PULL REQUEST #${PR_NUMBER} ---\n\n${diff}`;
const result = await runOpenAICompatibleCascade({ providers, systemPrompt, userPrompt });

if (!result.reviewBody) {
  const warnBody = `**Verdict**: COMMENT\n\n#### Deep Reasoning Auditor Unavailable\nAll configured deep-reasoning providers hit transient errors or rate limits (${result.lastError || 'unknown'}). Degrading gracefully without blocking merge.`;
  await postCommentWithRetry({ repo: REPO, prNumber: PR_NUMBER, githubToken: GITHUB_TOKEN, body: warnBody });
  console.warn('All deep-reasoning providers failed transiently; degrading gracefully.');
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
  console.error(`Deep Reasoning Auditor (${result.provider}) returned REQUEST_CHANGES. Gating PR #${PR_NUMBER}.`);
  process.exit(1);
}

console.log(`Deep Reasoning Auditor (${result.provider}) passed with ${result.verdict} for PR #${PR_NUMBER}.`);
process.exit(0);
