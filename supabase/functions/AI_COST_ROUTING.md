# Volt AI: model routing, cost tracking and spend limits (v3)

Covers `voltsim-assistant` and `moderate-post`. Nothing here changes authentication, subscriptions, Flutter or existing tables. (Volt has no Free/Plus/Pro tiers in code; none were invented.)

## 1. Models (configurable, none hard-wired)

| Tier | Default | Secret | Used for |
|---|---|---|---|
| Lite | `gemini-3.5-flash-lite` | `GEMINI_MODEL_LITE` | definitions, short facts, moderation first pass |
| Standard | `gemini-3.8-flash` | `GEMINI_MODEL_STANDARD` (legacy `GEMINI_ASSISTANT_MODEL` honoured) | calculations, circuit build/edit, troubleshooting, simulator repair, moderation second opinion |
| Pro | = Standard (**disabled**) | `GEMINI_MODEL_PRO` (leave unset) | only if set to a different model |

Hard problems use **Standard with high thinking**. Explicit "troubleshoot / not working / debug" requests now always route to Standard even with no circuit attached.

Thinking: `AI_THINKING_LITE|STANDARD|HARD` = `off|low|medium|high`. `gemini-3.8-flash` rejects `minimal`, so "off" becomes `low` for it (per attempt model).

### Fallback rules (`fallbackChain`)
* **Lite → Standard** (then the pro model if enabled).
* **Standard → only an explicitly configured stronger model** (`GEMINI_MODEL_PRO`) or an extra `*_FALLBACK_MODEL` that is **not** Lite-class. Otherwise: **controlled failure**, never a silent drop to Lite.
* Same for circuits, troubleshooting, repairs and the moderation second opinion.
* `GEMINI_ASSISTANT_FALLBACK_MODEL` / `GEMINI_MODERATION_FALLBACK_MODEL` set to a Lite model are ignored for Standard.

## 2. Secrets: keep / remove / new

| Secret | Action |
|---|---|
| `GEMINI_API_KEY` | keep |
| `GEMINI_MODEL_LITE`, `GEMINI_MODEL_STANDARD` | **set** |
| `GEMINI_ASSISTANT_MODEL` | optional; only used if `GEMINI_MODEL_STANDARD` is unset |
| **`GEMINI_MODERATION_MODEL`** | **remove.** It no longer pins a model or disables two-stage moderation; it is ignored (a warning is logged). |
| `GEMINI_MODERATION_MODEL_LITE` / `_STANDARD` | optional per-moderation overrides |
| `GEMINI_MODERATION_THINKING_BUDGET` | keep if set (applies to the Standard pass) |
| `AI_ROUTING_ENABLED=false` | kill switch: assistant all-Standard; moderation single Standard pass (still no publish on failure) |
| `AI_THINKING_*`, `AI_PRICING_JSON`, `AI_ALERT_WEBHOOK_URL`, `*_FALLBACK_MODEL` | optional |
| `AI_RESERVE_USD`, `AI_RESERVE_MODERATION_USD` | **no longer used** (reservations are computed per request) |

**Migration of an existing deployment:** `supabase secrets unset GEMINI_MODERATION_MODEL` (or leave it: it is ignored). Effect: moderation moves from the old pinned model to Lite + Standard (`gemini-3.8-flash`) — safer, slightly dearer on the second opinion.

## 3. Pricing used (USD per 1M tokens)

| Model | Input | Output (incl. thinking) | Cached |
|---|---|---|---|
| gemini-3.8-flash until 2026-12-31 | 0.75 | 3.75 | 0.075 |
| gemini-3.8-flash **from 2027-01-01** | **1.50** | **7.50** | 0.15 |
| gemini-3.5-flash-lite | 0.30 | 2.50 | 0.03 |

Date-aware schedule in `_shared/ai_models.ts`. **Confirm the Flash-Lite price on Google's own pricing page** (I only found it via third-party pages citing Google). Override without redeploy: `AI_PRICING_JSON`. Re-check before 2027-01-01.

## 4. Spend limits — FAIL CLOSED

* `volt_ai_budget` (one row): daily $10, monthly $150, per-user daily optional. Owner-only edit.
* **Reservation follows the real request.** Before *every* Gemini call the code computes a worst case (estimated prompt tokens + the route's full `maxOutputTokens` at the dearest model in the fallback chain × 2 for one invalid-JSON retry) and makes sure the request's hold covers *cost billed so far + that bound*. `volt_ai_reserve` opens the hold; `volt_ai_topup` raises it atomically (same advisory lock, same limit checks). So repairs, the final escalation, truncation retries and the moderation second opinion are each covered before they run.
* Moderation reserves **both passes** up front.
* The fixed $0.05 / $0.005 guesses are gone.
* If a top-up is refused: during repairs the partial work is returned as `invalid` (never as success); on the first call, 503.
* **No fail-open:** database unreachable, RPC error, empty/unexpected result, missing budget row (`scope: config`), expired hold (`scope: hold`) → no billable call. Assistant: controlled **503** `ai_budget` with `Retry-After`. Moderation: no AI call, the post is saved as `pending_review` (visible only to its author) — a deliberate choice so a user's post is never lost.
* The only way to run without limits is the owner setting `enabled=false` in `volt_ai_budget`.
* Residual risk: the estimate is an upper bound for one call, but real tokens could exceed it only if Gemini ignored `maxOutputTokens`; image token cost is estimated at 2,500 per image. Users cannot read or write usage/limits (tested).

## 5. Usage accounting

* `volt_ai_request_log`: one row per user request with the **total** cost (unchanged), plus `requested_model`, final `model`, `escalated`, `fell_back`, `success`.
* **New `volt_ai_model_usage`**: one row per (request, model) with calls, input / output / thinking / cached tokens and cost. Written in the same transaction as the request row.
* Views (owner-only): `volt_ai_cost_summary` (unchanged), **`volt_ai_model_summary`** (per model: requests, tokens, cost, how many were in escalated / fallback requests), **`volt_ai_routing_summary`** (handled by Lite, handled by Standard, escalated, fallback, failed, total cost, avg cost per request).

## 6. VoltSim quality

* A circuit is a success only if it passes **structural validation and the electrical-design check**. Either failure triggers repairs (max 2) and the one final high-thinking attempt (pro model only if configured). Anything still failing is returned `invalid`, action `none`, nothing applied, with the remaining problems and the model/validator warnings listed.
* Circuit routes never use Lite; weak Lite answers are re-asked on Standard once; deadline 100 s.

## 7. Duplicates and posts

* Assistant fingerprint = SHA-1 over user, session, intent, prompt and **hashes of the circuit JSON, simulator state, proposed circuit and every image's bytes**. 10 s slot, fails open (budget reservation still protects cost).
* Posts: (1) an identical post by the same author in the same space within 5 minutes returns the existing post (`duplicate: true`) before quota/Gemini; (2) a 30 s in-flight slot returns 409 `duplicate_request`. Residual: a double submit within the same instant on two servers before either slot is written; the post lookup catches later retries.

## 8. Moderation safety

* High-confidence "published" Lite verdict → no second opinion. **Every other Lite verdict → Standard**, whose verdict is final.
* Standard failure/unusable/budget → `pending_review`. The Lite verdict is never used alone then. If Lite itself fell forward to Standard it counts as the Standard verdict.
* Only `decide()==="published"` with a verdict is public. Images unloadable, budget unavailable, all errors → `pending_review`.
* **Community security (verified, not assumed):** `volt_community_and_verification.sql` (line ~1010) *creates* the INSERT policy "enrolled users create posts"; `ai_moderation_and_assistant.sql` drops it only if run afterwards. So protection depended on run order. Use **`volt_posts_lockdown.sql`**: drops the policy, adds RESTRICTIVE deny policies for INSERT/UPDATE, revokes INSERT/UPDATE/TRUNCATE from `anon`/`authenticated`. Service role, SECURITY DEFINER counter triggers, own-post SELECT and DELETE keep working (tested). The Flutter app only inserts via `moderate-post` and only deletes directly. **Re-run it after any future re-run of the community migration.**

## 9. Prerequisites (resolved)

Run order: `schema.sql` → `lessons_admin.sql` → `volt_community_and_verification.sql` → `ai_moderation_and_assistant.sql` (and later `volt_structure_roles_xp.sql`, which redefines `volt_can_post`) → `voltsim_chat_history.sql` → **`volt_ai_cost_control.sql`** → **`volt_posts_lockdown.sql`**.

Required existing objects: `auth.users`; `public.is_owner()` (community); `public.volt_ai_usage`, `public.volt_ai_consume(uuid,text,text,integer)`, `volt_can_post`, `volt_moderation_log` (ai_moderation); `volt_posts`, `volt_spaces` (community); `lessons`, `circuits` (schema); `voltsim_chat_sessions`, `voltsim_chat_messages` (chat history). `volt_ai_cost_control.sql` checks the first four itself and stops with a clear message; the lockdown checks `volt_posts`.

## 10. Tests

Mocked (Node, no network) — **132 pass**:
```
node --experimental-strip-types --test supabase/functions/tests/functions_test.ts supabase/functions/tests/ai_routing_test.ts supabase/functions/tests/ai_flow_test.ts supabase/functions/tests/ai_safety_test.ts
```
Scratch PostgreSQL 16 (not Supabase) — **all pass** (65 checks: reservations, top-ups, concurrency, per-model rows, views, permissions, preflight failure, lockdown):
```
PGHOST=... PGPORT=... PGUSER=postgres bash supabase/tests/ai_cost_control_db_test.sh
```
Not run: Flutter tests (no Dart here; Flutter code was not changed).

**Still requires live Gemini / Supabase:** Gemini accepts both model IDs and thinking levels; real token counts vs ledger and vs the 2,500/image estimate; RLS with real JWTs (`auth.uid()`, `is_owner()`); real Supabase role grants (default privileges) after the lockdown; concurrent Edge Function invocations; `moderate-post` end to end (published / pending / rejected / second-opinion failure by revoking the key); a direct client INSERT into `volt_posts` being refused; Standard outage returning a controlled failure; price confirmation.

## 11. Deployment (nothing has been run)

1. Back up. Confirm prerequisites (section 9).
2. SQL editor: run `volt_ai_cost_control.sql`, then `volt_posts_lockdown.sql` (both re-runnable).
3. Secrets: `supabase secrets set GEMINI_MODEL_LITE=gemini-3.5-flash-lite GEMINI_MODEL_STANDARD=gemini-3.8-flash` and `supabase secrets unset GEMINI_MODERATION_MODEL`.
4. `supabase functions deploy voltsim-assistant` and `supabase functions deploy moderate-post`. **Deploy the functions before relying on the new SQL for moderation, but run the SQL first:** the new functions call `volt_ai_reserve/topup`, and fail closed (503 / pending review) until it exists.
5. Smoke tests: a definition question; a build request; a post; an attempted direct INSERT (must fail); `select * from volt_ai_routing_summary, volt_ai_model_summary;`.
6. Rollback: redeploy the functions you had before (they do not use any of the new SQL, which is purely additive: new tables, functions and views). Emergency switch without redeploying: `AI_ROUTING_ENABLED=false`. The lockdown's rollback is in the comments of `volt_posts_lockdown.sql`.
