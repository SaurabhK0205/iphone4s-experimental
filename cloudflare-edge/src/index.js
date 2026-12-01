import { DurableObject } from "cloudflare:workers";

const VALID_EXPRESSIONS = new Set([
  "neutral",
  "happy",
  "surprised",
  "skeptical",
  "angry",
  "sleep",
  "thinking",
]);

const DEFAULT_PERSONALITY = {
  humor_percent: 75,
  honesty_percent: 90,
};

const MAX_HISTORY_TURNS = 10;
const MAX_AUDIO_B64_CHARS = 20 * 1024 * 1024;
const MAX_IMAGE_B64_CHARS = 14 * 1024 * 1024;

function clampPercent(val, fallback) {
  const n = Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(0, Math.min(100, Math.round(n)));
}

function rejectEmDashes(text) {
  if (typeof text !== "string") return "";
  if (/[\u2014\u2013]/.test(text)) {
    throw new Error("Model output contained banned em-dash character");
  }
  return text;
}

function jsonResponse(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });
}

function buildSystemPrompt(personality) {
  const humor = clampPercent(personality?.humor_percent, DEFAULT_PERSONALITY.humor_percent);
  const honesty = clampPercent(personality?.honesty_percent, DEFAULT_PERSONALITY.honesty_percent);
  return (
    `You are TARS, the autonomous robotic companion from Interstellar, operating on a physical iPhone 4S desk companion.\n` +
    `Current parameter settings: Humor=${humor}%, Honesty=${honesty}%.\n\n` +
    `Personality and Behavioral Rules:\n` +
    `1. Tone: Deadpan, dry, concise, witty when humor is high, brutally candid when honesty is high.\n` +
    `2. Strict Anti-AI-Slop: NEVER use em-dash characters. Never apologize sycophantically. Never write conversational filler.\n` +
    `3. Spoken Brevity: Keep the 'speech' field concise (1 to 3 short sentences) because it will be spoken out loud.\n` +
    `4. Physical Reflexes: You control a real physical iPhone 4S with animated retina vector eyes, an LED torch, and haptics.\n` +
    `5. Output Format: You MUST reply ONLY with a valid JSON object matching this exact schema:\n` +
    `{\n` +
    `  "speech": "Text to be spoken aloud by TARS",\n` +
    `  "expression": "neutral" | "happy" | "surprised" | "skeptical" | "angry" | "sleep" | "thinking",\n` +
    `  "look_at": [0.0, 0.0],\n` +
    `  "torch": false,\n` +
    `  "haptic": "pulse" | "double" | null\n` +
    `}\n` +
    `Valid expression names: neutral, happy, surprised, skeptical, angry, sleep, thinking.\n` +
    `look_at coordinates range from [-1.0, -1.0] (top-left) to [1.0, 1.0] (bottom-right), with [0.0, 0.0] centered.`
  );
}

function normalizeTarsAction(rawText) {
  let cleaned = String(rawText || "").trim();
  const fenceMatch = cleaned.match(/```(?:json)?\s*([\s\S]*?)```/i);
  if (fenceMatch) {
    cleaned = fenceMatch[1].trim();
  }
  let parsed = null;
  try {
    parsed = JSON.parse(cleaned);
  } catch {
    const start = cleaned.indexOf("{");
    const end = cleaned.lastIndexOf("}");
    if (start !== -1 && end > start) {
      try {
        parsed = JSON.parse(cleaned.slice(start, end + 1));
      } catch {
        parsed = null;
      }
    }
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error("Malformed JSON action from model");
  }

  const speech = rejectEmDashes(typeof parsed.speech === "string" ? parsed.speech.trim() : "");
  if (!speech) {
    throw new Error("Empty speech field in model action");
  }

  let expression = typeof parsed.expression === "string" ? parsed.expression.trim().toLowerCase() : "neutral";
  if (!VALID_EXPRESSIONS.has(expression)) {
    expression = "neutral";
  }

  let lookAt = [0.0, 0.0];
  if (Array.isArray(parsed.look_at) && parsed.look_at.length >= 2) {
    const lx = Number(parsed.look_at[0]);
    const ly = Number(parsed.look_at[1]);
    if (Number.isFinite(lx) && Number.isFinite(ly)) {
      lookAt = [
        Math.max(-1.0, Math.min(1.0, lx)),
        Math.max(-1.0, Math.min(1.0, ly)),
      ];
    }
  }

  const torch = Boolean(parsed.torch);
  const haptic = parsed.haptic === "pulse" || parsed.haptic === "double" ? parsed.haptic : null;

  return { speech, expression, look_at: lookAt, torch, haptic };
}

function base64ToUint8Array(b64) {
  const binary = atob(b64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

async function fetchWithBackoff(url, options, maxAttempts = 2) {
  let lastResp = null;
  let lastErr = null;
  for (let attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      const resp = await fetch(url, {
        ...options,
        signal: options?.signal || AbortSignal.timeout(12000),
      });
      if (resp.ok || (resp.status !== 429 && resp.status < 500)) {
        return resp;
      }
      lastResp = resp;
    } catch (err) {
      lastErr = err;
    }
    if (attempt + 1 < maxAttempts) {
      const delayMs = 250 * (attempt + 1);
      await new Promise((resolve) => setTimeout(resolve, delayMs));
    }
  }
  if (lastResp) return lastResp;
  throw lastErr || new Error("Upstream fetch failed");
}

async function transcribeWithGroq(audioBytes, apiKey) {
  const form = new FormData();
  const blob = new Blob([audioBytes], { type: "audio/wav" });
  form.append("file", blob, "audio.wav");
  form.append("model", "whisper-large-v3-turbo");
  form.append("response_format", "json");

  const resp = await fetchWithBackoff("https://api.groq.com/openai/v1/audio/transcriptions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "User-Agent": "TARS-PhysicalAgent/1.0",
    },
    body: form,
  });
  if (!resp.ok) {
    throw new Error(`Groq STT HTTP ${resp.status}`);
  }
  const data = await resp.json();
  if (!data || typeof data.text !== "string") {
    throw new Error("Malformed Groq STT response");
  }
  return data.text.trim();
}

async function transcribeWithCloudflareAI(audioBytes, aiBinding) {
  if (!aiBinding) {
    throw new Error("Workers AI binding unavailable");
  }
  const res = await aiBinding.run("@cf/openai/whisper", {
    audio: Array.from(audioBytes),
  });
  if (!res || typeof res.text !== "string") {
    throw new Error("Malformed Cloudflare Whisper response");
  }
  return res.text.trim();
}

function buildOpenAIMessages(systemPrompt, history, transcript, frontImageB64, backImageB64) {
  const messages = [{ role: "system", content: systemPrompt }];
  for (const item of history) {
    if (item && (item.role === "user" || item.role === "assistant") && typeof item.content === "string") {
      messages.push({ role: item.role, content: item.content });
    }
  }
  const hasVision = Boolean(frontImageB64 || backImageB64);
  if (!hasVision) {
    messages.push({ role: "user", content: transcript });
    return messages;
  }
  const parts = [{ type: "text", text: transcript }];
  if (frontImageB64) {
    parts.push({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${frontImageB64}` } });
  }
  if (backImageB64) {
    parts.push({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${backImageB64}` } });
  }
  messages.push({ role: "user", content: parts });
  return messages;
}

async function thinkGroq(env, systemPrompt, history, transcript, frontImageB64, backImageB64) {
  if (!env.GROQ_API_KEY) throw new Error("GROQ_API_KEY missing");
  const hasVision = Boolean(frontImageB64 || backImageB64);
  const model = hasVision ? "qwen/qwen3.8-27b" : "openai/gpt-oss-120b";
  const body = {
    model,
    messages: buildOpenAIMessages(systemPrompt, history, transcript, frontImageB64, backImageB64),
    temperature: 0.6,
    max_tokens: 320,
  };
  if (!hasVision) {
    body.response_format = { type: "json_object" };
  }
  const resp = await fetchWithBackoff("https://api.groq.com/openai/v1/chat/completions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.GROQ_API_KEY}`,
      "Content-Type": "application/json",
      "User-Agent": "TARS-PhysicalAgent/1.0",
    },
    body: JSON.stringify(body),
  });
  if (!resp.ok) {
    throw new Error(`Groq chat HTTP ${resp.status}`);
  }
  const data = await resp.json();
  const content = data?.choices?.[0]?.message?.content;
  if (!content) throw new Error("Empty Groq response");
  return { action: normalizeTarsAction(content), provider: "groq" };
}

async function thinkCloudflareAI(env, systemPrompt, history, transcript, frontImageB64, backImageB64) {
  if (!env.AI) throw new Error("Workers AI binding missing");
  const hasVision = Boolean(frontImageB64 || backImageB64);
  const model = hasVision ? "@cf/meta/llama-3.2-11b-vision-instruct" : "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
  const messages = buildOpenAIMessages(systemPrompt, history, transcript, frontImageB64, backImageB64);
  const res = await env.AI.run(model, {
    messages,
    max_tokens: 320,
    temperature: 0.6,
  });
  let content = res?.response;
  if (content && typeof content === "object") {
    if (Object.keys(content).length === 0) {
      throw new Error("Empty dict from Cloudflare Workers AI");
    }
    content = JSON.stringify(content);
  }
  if (!content || typeof content !== "string") {
    throw new Error("Empty Cloudflare Workers AI response");
  }
  return { action: normalizeTarsAction(content), provider: "cloudflare_ai" };
}

async function thinkOpenRouter(env, systemPrompt, history, transcript, frontImageB64, backImageB64) {
  if (!env.OPENROUTER_API_KEY) throw new Error("OPENROUTER_API_KEY missing");
  const hasVision = Boolean(frontImageB64 || backImageB64);
  const model = hasVision ? "openrouter/free" : "nvidia/nemotron-3.5-lightning:free";
  const body = {
    model,
    messages: buildOpenAIMessages(systemPrompt, history, transcript, frontImageB64, backImageB64),
    temperature: 0.6,
    max_tokens: 320,
  };
  const resp = await fetchWithBackoff("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.OPENROUTER_API_KEY}`,
      "Content-Type": "application/json",
      "HTTP-Referer": "https://github.com/SaurabhK0205/iphone4s-experimental",
      "X-Title": "TARS-PhysicalAgent-Edge",
    },
    body: JSON.stringify(body),
  });
  if (!resp.ok) {
    throw new Error(`OpenRouter HTTP ${resp.status}`);
  }
  const data = await resp.json();
  const content = data?.choices?.[0]?.message?.content;
  if (!content) throw new Error("Empty OpenRouter response");
  return { action: normalizeTarsAction(content), provider: "openrouter" };
}

async function thinkGemini(env, systemPrompt, history, transcript, frontImageB64, backImageB64) {
  if (!env.GEMINI_API_KEY) throw new Error("GEMINI_API_KEY missing");
  const url = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent";
  const contents = [];
  for (const item of history) {
    if (item && (item.role === "user" || item.role === "assistant") && typeof item.content === "string") {
      contents.push({
        role: item.role === "assistant" ? "model" : "user",
        parts: [{ text: item.content }],
      });
    }
  }
  const userParts = [{ text: transcript }];
  if (frontImageB64) {
    userParts.push({ inline_data: { mime_type: "image/jpeg", data: frontImageB64 } });
  }
  if (backImageB64) {
    userParts.push({ inline_data: { mime_type: "image/jpeg", data: backImageB64 } });
  }
  contents.push({ role: "user", parts: userParts });

  const resp = await fetchWithBackoff(url, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-goog-api-key": env.GEMINI_API_KEY,
    },
    body: JSON.stringify({
      system_instruction: { parts: [{ text: systemPrompt }] },
      contents,
      generationConfig: {
        temperature: 0.6,
        maxOutputTokens: 320,
        responseMimeType: "application/json",
      },
    }),
  });
  if (!resp.ok) {
    throw new Error(`Gemini HTTP ${resp.status}`);
  }
  const data = await resp.json();
  const content = data?.candidates?.[0]?.content?.parts?.[0]?.text;
  if (!content) throw new Error("Empty Gemini response");
  return { action: normalizeTarsAction(content), provider: "gemini" };
}

async function loadPersonality(env) {
  if (!env.TARS_STATE) return { ...DEFAULT_PERSONALITY };
  try {
    const stored = await env.TARS_STATE.get("personality", "json");
    if (stored && typeof stored === "object") {
      return {
        humor_percent: clampPercent(stored.humor_percent, DEFAULT_PERSONALITY.humor_percent),
        honesty_percent: clampPercent(stored.honesty_percent, DEFAULT_PERSONALITY.honesty_percent),
      };
    }
  } catch {
    // Fallback to defaults on KV read errors
  }
  return { ...DEFAULT_PERSONALITY };
}

async function savePersonality(env, updates) {
  const current = await loadPersonality(env);
  const next = {
    humor_percent: clampPercent(updates?.humor_percent, current.humor_percent),
    honesty_percent: clampPercent(updates?.honesty_percent, current.honesty_percent),
  };
  if (env.TARS_STATE) {
    await env.TARS_STATE.put("personality", JSON.stringify(next));
  }
  return next;
}

function isAuthorized(request, env) {
  const expected = typeof env.TARS_EDGE_TOKEN === "string" ? env.TARS_EDGE_TOKEN.trim() : "";
  if (!expected) return false;
  const authHeader = request.headers.get("Authorization") || "";
  return authHeader === `Bearer ${expected}`;
}

export class TarsSession extends DurableObject {
  async fetch(request) {
    if (!isAuthorized(request, this.env)) {
      return jsonResponse({ error: "unauthorized" }, 401);
    }
    const upgradeHeader = request.headers.get("Upgrade") || "";
    if (upgradeHeader.toLowerCase() !== "websocket") {
      return jsonResponse({ error: "Expected Upgrade: websocket" }, 426);
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);

    // WebSocket Hibernation API: zero idle CPU billing between messages
    this.ctx.acceptWebSocket(server);

    return new Response(null, {
      status: 101,
      webSocket: client,
    });
  }

  async webSocketMessage(ws, message) {
    const rawSize = typeof message === "string"
      ? new TextEncoder().encode(message).byteLength
      : (message?.byteLength || 0);
    if (rawSize > MAX_AUDIO_B64_CHARS + 2 * 1024 * 1024) {
      ws.send(JSON.stringify({ type: "error", error: "payload_too_large" }));
      return;
    }
    let msg = null;
    try {
      const raw = typeof message === "string" ? message : new TextDecoder().decode(message);
      msg = JSON.parse(raw);
    } catch {
      ws.send(JSON.stringify({ type: "error", error: "invalid_json" }));
      return;
    }

    if (!msg || typeof msg !== "object") {
      ws.send(JSON.stringify({ type: "error", error: "invalid_payload" }));
      return;
    }

    const msgType = typeof msg.type === "string" ? msg.type : "";

    if (msgType === "ping") {
      ws.send(JSON.stringify({ type: "pong", ts: Date.now() }));
      return;
    }

    if (msgType === "hello") {
      const personality = await loadPersonality(this.env);
      const history = (await this.ctx.storage.get("history")) || [];
      ws.send(
        JSON.stringify({
          type: "welcome",
          personality,
          history_length: Array.isArray(history) ? history.length : 0,
        })
      );
      return;
    }

    if (msgType === "set_personality") {
      const personality = await savePersonality(this.env, msg);
      ws.send(JSON.stringify({ type: "personality_updated", personality }));
      return;
    }

    if (msgType === "clear_history") {
      const epoch = ((await this.ctx.storage.get("history_epoch")) || 0) + 1;
      await this.ctx.storage.put("history_epoch", epoch);
      await this.ctx.storage.delete("history");
      ws.send(JSON.stringify({ type: "history_cleared" }));
      return;
    }

    if (msgType === "turn") {
      try {
        const startEpoch = (await this.ctx.storage.get("history_epoch")) || 0;
        let transcript = typeof msg.text === "string" ? msg.text.trim() : "";
        const audioB64 = typeof msg.audio_b64 === "string" ? msg.audio_b64 : "";
        const frontB64 = typeof msg.front_image_b64 === "string" ? msg.front_image_b64 : "";
        const backB64 = typeof msg.back_image_b64 === "string" ? msg.back_image_b64 : "";

        if (audioB64.length > MAX_AUDIO_B64_CHARS) {
          ws.send(JSON.stringify({ type: "error", error: "audio_too_large" }));
          return;
        }
        if (frontB64.length > MAX_IMAGE_B64_CHARS || backB64.length > MAX_IMAGE_B64_CHARS) {
          ws.send(JSON.stringify({ type: "error", error: "image_too_large" }));
          return;
        }

        if (!transcript && audioB64) {
          const audioBytes = base64ToUint8Array(audioB64);
          if (this.env.GROQ_API_KEY) {
            try {
              transcript = await transcribeWithGroq(audioBytes, this.env.GROQ_API_KEY);
            } catch {
              transcript = await transcribeWithCloudflareAI(audioBytes, this.env.AI);
            }
          } else {
            transcript = await transcribeWithCloudflareAI(audioBytes, this.env.AI);
          }
        }

        if (!transcript) {
          ws.send(JSON.stringify({ type: "error", error: "empty_transcript" }));
          return;
        }

        const personality = await loadPersonality(this.env);
        const systemPrompt = buildSystemPrompt(personality);
        const history = ((await this.ctx.storage.get("history")) || []).slice(-MAX_HISTORY_TURNS);

        const tiers = [
          () => thinkGroq(this.env, systemPrompt, history, transcript, frontB64, backB64),
          () => thinkCloudflareAI(this.env, systemPrompt, history, transcript, frontB64, backB64),
          () => thinkOpenRouter(this.env, systemPrompt, history, transcript, frontB64, backB64),
          () => thinkGemini(this.env, systemPrompt, history, transcript, frontB64, backB64),
        ];

        let result = null;
        const errors = [];
        for (const runTier of tiers) {
          try {
            result = await runTier();
            if (result) break;
          } catch (err) {
            errors.push(err instanceof Error ? err.message : String(err));
          }
        }

        if (!result) {
          ws.send(
            JSON.stringify({
              type: "error",
              error: "all_tiers_failed",
              details: errors,
            })
          );
          return;
        }

        const currentEpoch = (await this.ctx.storage.get("history_epoch")) || 0;
        if (currentEpoch === startEpoch) {
          const nextHistory = [
            ...history,
            { role: "user", content: transcript },
            { role: "assistant", content: result.action.speech },
          ].slice(-MAX_HISTORY_TURNS);
          await this.ctx.storage.put("history", nextHistory);
        }

        ws.send(
          JSON.stringify({
            type: "action",
            transcript,
            action: result.action,
            provider: result.provider,
          })
        );
      } catch (err) {
        ws.send(
          JSON.stringify({
            type: "error",
            error: "turn_failed",
            message: err instanceof Error ? err.message : String(err),
          })
        );
      }
      return;
    }

    ws.send(JSON.stringify({ type: "error", error: "unknown_message_type" }));
  }

  async webSocketClose(ws, code, reason, wasClean) {
    try {
      ws.close(code, reason || "closed");
    } catch {
      // Socket already closed
    }
  }

  async webSocketError(ws, error) {
    try {
      ws.close(1011, "websocket_error");
    } catch {
      // Ignore close failure
    }
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (url.pathname === "/health") {
      return jsonResponse({
        status: "ok",
        worker: "tars-physical-agent-edge",
        hibernation: true,
        kv_bound: Boolean(env.TARS_STATE),
        ai_bound: Boolean(env.AI),
      });
    }

    if (!isAuthorized(request, env)) {
      return jsonResponse({ error: "unauthorized" }, 401);
    }

    if (url.pathname === "/personality") {
      if (request.method === "GET") {
        const personality = await loadPersonality(env);
        return jsonResponse({ status: "ok", personality });
      }
      if (request.method === "POST") {
        let body = null;
        try {
          body = await request.json();
        } catch {
          return jsonResponse({ error: "invalid_json" }, 400);
        }
        const personality = await savePersonality(env, body);
        return jsonResponse({ status: "ok", personality });
      }
      return jsonResponse({ error: "method_not_allowed" }, 405);
    }

    if (url.pathname === "/ws") {
      const sessionId = url.searchParams.get("session") || "iphone4s-primary";
      const id = env.TARS_SESSION.idFromName(sessionId);
      const stub = env.TARS_SESSION.get(id);
      return stub.fetch(request);
    }

    return jsonResponse(
      {
        service: "tars-physical-agent-edge",
        endpoints: ["/health", "/personality", "/ws"],
      },
      200
    );
  },
};
