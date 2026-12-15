// Cost model for the AI routing. Run:
//   node --experimental-strip-types supabase/functions/tests/cost_report.ts
//
// WHAT IS MEASURED: system-prompt sizes (real prompts, ~4 chars per token) and
// how the router classifies a sample set of questions.
// WHAT IS ASSUMED: output/thinking token counts per category and the mix of
// categories. Replace the assumptions with real numbers from
// volt_ai_cost_summary once the app has live traffic.
import { buildChatPrompt, buildSystemPrompt } from "../_shared/assistant_prompt.ts";
import { estimateCost, loadPrices } from "../_shared/ai_models.ts";
import { classifyAssistant } from "../_shared/ai_router.ts";

const tok = (s: string) => Math.ceil(s.length / 4);
const prices = loadPrices();
// Priced at the post-2026 rates (gemini-3.8-flash doubles on 2027-01-01). Set AT=2026-12-15 for current rates.
const AT = new Date(process.env.AT ?? "2027-01-01");

// A catalogue the size of the app's (96 parts, ~3 pins, ~3 params each).
const catalogue = Array.from({ length: 96 }, (_, i) => ({
  type: `Component type number ${i}`,
  pins: ["anode (+)", "cathode (-)", "gate/control"],
  params: { value: 1000, tolerance: 5, maxPower: 0.25 },
  ground: false,
  note: i % 3 === 0 ? "Typical beginner part; observe polarity." : undefined,
})) as any;

const full = tok(buildSystemPrompt("analog", catalogue));
const chat = tok(buildChatPrompt("analog", "chat"));
const lite = tok(buildChatPrompt("analog", "lite"));
console.log(`System prompt tokens (estimate): full=${full} chat=${chat} lite=${lite}\n`);

const circuit = (n: number) => ({ components: Array.from({ length: n }, () => ({})) });
const sample: Array<[string, any]> = [
  ["What is a resistor?", {}],
  ["What does a capacitor do?", {}],
  ["Define voltage", {}],
  ["Difference between AC and DC", {}],
  ["What is Ohm's law?", {}],
  ["Calculate the current through 330 ohm at 5V", {}],
  ["What resistor do I need for a red LED on 9V at 15mA?", {}],
  ["How does a transistor switch work with a 10k base resistor?", {}],
  ["Why is my LED dim?", { circuit: circuit(4), simState: { running: true } }],
  ["Explain what my circuit does", { circuit: circuit(5), simState: { running: true } }],
  ["Build a simple LED circuit", {}],
  ["Add a switch to my circuit", { circuit: circuit(4) }],
  ["Make a voltage divider giving 3.3V from 9V", {}],
  ["Replace the resistor with a potentiometer", { circuit: circuit(5) }],
  ["Convert this schematic", { intent: "image_to_circuit", imageCount: 1 }],
  ["Design a Wien bridge oscillator at 1 kHz", {}],
  ["Why does my Wien bridge oscillator not oscillate?", { circuit: circuit(8), simState: { running: true } }],
  ["Why is the output unstable?", { circuit: circuit(12), simState: { errors: ["did not converge"] } }],
  ["Build a 4-bit counter with flip-flops", {}],
  ["Compare the gain of these two amplifier stages in my circuit", { circuit: circuit(14), simState: { running: true } }],
  ["fix it", { intent: "sim_repair", circuit: circuit(7), simState: { errors: ["singular"] } }],
  ["Design a two-stage amplifier with feedback", {}],
];
const counts = { low: 0, medium: 0, high: 0 } as Record<string, number>;
const rows = sample.map(([prompt, extra]) => {
  const r = classifyAssistant({ prompt, intent: "auto", imageCount: 0, circuit: null, simState: null, historyTurns: 1, ...extra });
  counts[r.complexity]++;
  return { prompt, r };
});
for (const { prompt, r } of rows) {
  console.log(`${r.complexity.padEnd(6)} ${r.tier.padEnd(8)} ${r.promptMode.padEnd(5)} ${prompt}`);
}
console.log(`\nSample routing: low=${counts.low} medium=${counts.medium} high=${counts.high} of ${sample.length}\n`);

// ---- assumed per-request token use (context turn ~700 tokens; history ~300/turn)
interface Case { label: string; old: [number, number]; neu: [string, number, number, number] }
// [model, prompt tokens, output tokens, thinking tokens]
const OLD_MODEL = "gemini-3.8-flash"; // "before" = everything on the standard model, no routing
const ctx = 700, hist = 300;
const cases: Array<{ label: string; oldIn: number; oldOut: number; oldThink: number; model: string; newIn: number; newOut: number; newThink: number }> = [
  { label: "Low (definitions / short facts)", oldIn: full + ctx + 8 * hist, oldOut: 250, oldThink: 1500, model: "gemini-3.5-flash-lite", newIn: lite + 150 + 4 * hist, newOut: 250, newThink: 0 },
  { label: "Medium (calculation / explain)", oldIn: full + ctx + 8 * hist, oldOut: 500, oldThink: 1500, model: "gemini-3.8-flash", newIn: chat + ctx + 6 * hist, newOut: 500, newThink: 800 },
  { label: "Medium (build / modify circuit)", oldIn: full + ctx + 8 * hist, oldOut: 1800, oldThink: 1500, model: "gemini-3.8-flash", newIn: full + ctx + 6 * hist, newOut: 1800, newThink: 1000 },
  { label: "High (hard analysis / repair)", oldIn: full + ctx + 8 * hist, oldOut: 2500, oldThink: 1500, model: "gemini-3.8-flash", newIn: full + ctx + 8 * hist, newOut: 2500, newThink: 2000 },
];
const per1000: Record<string, { old: number; neu: number }> = {};
console.log("Estimated USD per 1,000 requests (assistant):");
for (const c of cases) {
  const o = estimateCost({ model: OLD_MODEL, promptTokens: c.oldIn, outputTokens: c.oldOut, thinkingTokens: c.oldThink, cachedTokens: 0 }, prices, AT) * 1000;
  const n = estimateCost({ model: c.model, promptTokens: c.newIn, outputTokens: c.newOut, thinkingTokens: c.newThink, cachedTokens: 0 }, prices, AT) * 1000;
  per1000[c.label] = { old: o, neu: n };
  console.log(`  ${c.label.padEnd(36)} before $${o.toFixed(2).padStart(6)}   after $${n.toFixed(2).padStart(6)}   (${c.model})`);
}
// Moderation: ~600 token prompt + post ~250, 80 output tokens.
const modTok = tok("x".repeat(3200)) + 300;
const modOld = estimateCost({ model: OLD_MODEL, promptTokens: modTok, outputTokens: 80, thinkingTokens: 0, cachedTokens: 0 }, prices, AT) * 1000;
const modLite = estimateCost({ model: "gemini-3.5-flash-lite", promptTokens: modTok, outputTokens: 80, thinkingTokens: 0, cachedTokens: 0 }, prices, AT);
const modStd = estimateCost({ model: OLD_MODEL, promptTokens: modTok, outputTokens: 80, thinkingTokens: 0, cachedTokens: 0 }, prices, AT);
for (const second of [0.1, 0.3]) {
  console.log(`  Moderation, ${Math.round(second * 100)}% second opinions          before $${modOld.toFixed(2).padStart(6)}   after $${((modLite + second * modStd) * 1000).toFixed(2).padStart(6)}`);
}

// ---- monthly projection for an assumed traffic mix
const mixes: Record<string, number[]> = {
  "Beginner-heavy (50/25/20/5)": [0.5, 0.25, 0.2, 0.05],
  "Builder-heavy (20/20/45/15)": [0.2, 0.2, 0.45, 0.15],
};
const labels = cases.map((c) => c.label);
for (const [name, w] of Object.entries(mixes)) {
  console.log(`\nMonthly assistant cost, mix ${name}:`);
  for (const n of [1000, 5000, 10000, 50000]) {
    let o = 0, nw = 0;
    labels.forEach((l, i) => { o += per1000[l].old * w[i] * (n / 1000); nw += per1000[l].neu * w[i] * (n / 1000); });
    console.log(`  ${String(n).padStart(6)} requests: before $${o.toFixed(2).padStart(8)}  after $${nw.toFixed(2).padStart(8)}  (${Math.abs(((o - nw) / o) * 100).toFixed(0)}% ${nw <= o ? "lower" : "HIGHER"}, model-based)`);
  }
}
