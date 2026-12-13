// benter-api: the Benter app's only server endpoint.
// Holds the OpenAI key (BENTER_OPENAI_API_KEY) so it never ships in the app,
// reads race cards, writes race briefs, and keeps each install's cloud backup.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const DAILY_PER_DEVICE = 40;
const DAILY_ALL_DEVICES = 600;
const MAX_SNAPSHOT_BYTES = 2_000_000;
const MAX_IMAGE_CHARS = 6_000_000;
const MODELS = [Deno.env.get("BENTER_OPENAI_MODEL"), "gpt-5-mini", "gpt-4.1-mini", "gpt-4o-mini"].filter(
  (m): m is string => !!m,
);

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

async function sha256(text: string) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(buf)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

// Registers the install on first contact, then checks its secret every time.
async function authorise(deviceId: string, secret: string) {
  const hash = await sha256(secret);
  const { data, error } = await db.from("benter_devices").select("secret_hash").eq("device_id", deviceId).maybeSingle();
  if (error) throw new Error("lookup failed");
  if (!data) {
    const { error: insertError } = await db.from("benter_devices").insert({ device_id: deviceId, secret_hash: hash });
    if (insertError) throw new Error("register failed");
    return true;
  }
  return data.secret_hash === hash;
}

async function withinLimits(deviceId: string) {
  const mine = await db.rpc("benter_bump_usage", { p_device: deviceId, p_limit: DAILY_PER_DEVICE });
  if (mine.error || mine.data !== true) return false;
  const all = await db.rpc("benter_bump_usage", { p_device: "*", p_limit: DAILY_ALL_DEVICES });
  return !all.error && all.data === true;
}

type Message = { role: string; content: unknown };

async function chat(messages: Message[], asJson: boolean) {
  const key = Deno.env.get("BENTER_OPENAI_API_KEY");
  if (!key) return { error: "ai_not_configured" as const };
  let last = "ai_failed";
  for (const model of MODELS) {
    const res = await fetch("https://api.openai.com/v1/chat/completions", {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ model, messages, ...(asJson ? { response_format: { type: "json_object" } } : {}) }),
    });
    if (res.ok) {
      const body = await res.json();
      const text = body?.choices?.[0]?.message?.content;
      if (typeof text === "string" && text.length > 0) return { text };
      last = "ai_empty";
      continue;
    }
    const detail = await res.text();
    console.error("openai", model, res.status, detail.slice(0, 300));
    if (res.status === 401) return { error: "ai_key_rejected" as const };
    if (res.status === 429) return { error: "ai_busy" as const };
    last = "ai_failed";
    // 400/404 usually means this model name is not available to the key: try the next one.
  }
  return { error: last };
}

const CARD_PROMPT = `You read horse racing race cards (screenshots or pasted text from betting apps, programs or past performances) and return one race as JSON.
Return exactly this shape:
{"track": string|null, "race_number": number|null, "distance": string|null, "surface": string|null,
 "runners": [{"number": number|null, "name": string, "odds": string|null, "morning_line": string|null,
   "jockey": string|null, "trainer": string|null, "scratched": boolean,
   "speed_last": number|null, "speed_avg": number|null, "days_off": number|null,
   "jockey_win_pct": number|null, "trainer_win_pct": number|null, "career_win_pct": number|null, "weight": number|null}]}
Rules: odds and morning_line are strings like "5-2", "9-5" or "8-1" exactly as shown (live odds in "odds", morning line in "morning_line").
Percentages are 0 to 100. Only include values that are visible; use null for anything not shown and never guess or invent horses.
If several races are shown, return the first complete one. If there is no race card at all, return {"runners": []}.`;

const BRIEF_PROMPT = `You are a careful horse racing analyst writing for one bettor who uses a Benter-style model (a fundamental model blended with the public odds, fractional Kelly staking, pari-mutuel pools that pay at final odds).
You get one race as JSON with each runner's odds, public probability, model probability, edge and factor inputs.
Write a short brief in plain text, under 170 words, no markdown symbols:
1) where the model disagrees most with the crowd and which inputs drive that;
2) what could make the model wrong here (missing inputs, small field, late odds moves, scratches);
3) one line on whether any bet clears the edge threshold.
Use only the numbers given. Do not invent form, injuries, news or results. Never promise a profit.`;

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "bad_json" }, 400);
  }
  const action = String(body.action ?? "");
  const deviceId = String(body.device_id ?? "");
  const secret = String(body.secret ?? "");
  if (!/^[A-Za-z0-9-]{16,64}$/.test(deviceId) || secret.length < 24 || secret.length > 128) {
    return json({ error: "bad_device" }, 400);
  }
  try {
    if (!(await authorise(deviceId, secret))) return json({ error: "forbidden" }, 403);

    if (action === "push") {
      const state = body.state;
      if (typeof state !== "object" || state === null) return json({ error: "bad_state" }, 400);
      if (JSON.stringify(state).length > MAX_SNAPSHOT_BYTES) return json({ error: "too_large" }, 413);
      const now = new Date().toISOString();
      const { error } = await db.from("benter_devices").update({ snapshot: state, snapshot_updated_at: now }).eq("device_id", deviceId);
      if (error) throw new Error("save failed");
      return json({ ok: true, saved_at: now });
    }

    if (action === "pull") {
      const { data, error } = await db.from("benter_devices").select("snapshot, snapshot_updated_at").eq("device_id", deviceId).maybeSingle();
      if (error) throw new Error("load failed");
      return json({ ok: true, state: data?.snapshot ?? null, saved_at: data?.snapshot_updated_at ?? null });
    }

    if (action === "parse_card") {
      const text = typeof body.text === "string" ? body.text.slice(0, 20000) : "";
      const image = typeof body.image_base64 === "string" ? body.image_base64 : "";
      if (!text && !image) return json({ error: "nothing_to_read" }, 400);
      if (image.length > MAX_IMAGE_CHARS) return json({ error: "too_large" }, 413);
      if (!(await withinLimits(deviceId))) return json({ error: "daily_limit" }, 429);
      const content: unknown[] = [{ type: "text", text: text ? `Race card text:\n${text}` : "Read the race card in this image." }];
      if (image) content.push({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${image}` } });
      const out = await chat([{ role: "system", content: CARD_PROMPT }, { role: "user", content }], true);
      if ("error" in out) return json({ error: out.error }, out.error === "ai_not_configured" ? 503 : 502);
      try {
        const card = JSON.parse(out.text);
        if (!Array.isArray(card.runners)) card.runners = [];
        return json({ ok: true, card });
      } catch {
        return json({ error: "ai_failed" }, 502);
      }
    }

    if (action === "brief") {
      const race = body.race;
      if (typeof race !== "object" || race === null) return json({ error: "bad_race" }, 400);
      const payload = JSON.stringify(race);
      if (payload.length > 30000) return json({ error: "too_large" }, 413);
      if (!(await withinLimits(deviceId))) return json({ error: "daily_limit" }, 429);
      const out = await chat([{ role: "system", content: BRIEF_PROMPT }, { role: "user", content: payload }], false);
      if ("error" in out) return json({ error: out.error }, out.error === "ai_not_configured" ? 503 : 502);
      return json({ ok: true, brief: out.text.trim() });
    }

    return json({ error: "unknown_action" }, 400);
  } catch (e) {
    console.error("benter-api", action, e);
    return json({ error: "server_error" }, 500);
  }
});
