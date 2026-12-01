# Volt AI features: moderation + VoltSim assistant

Both features call Gemini **only from Supabase Edge Functions**. `GEMINI_API_KEY` is a function secret and is never in the Flutter app.

## Files

**Created**
- `supabase/ai_moderation_and_assistant.sql` – migration (moderation columns, locked-down inserts, `volt_moderation_log` review queue, quota counters, updated `volt_feed_view`)
- `supabase/functions/moderate-post/index.ts`
- `supabase/functions/voltsim-assistant/index.ts`
- `supabase/functions/_shared/{gemini,moderation_policy,circuit_validator,assistant_prompt,quota,auth,cors}.ts`
- `supabase/functions/tests/functions_test.ts` (23 Node tests)
- `lib/voltSim/ai/{ai_catalogue,ai_context,ai_circuit_builder,voltsim_ai_service,voltsim_assistant_sheet}.dart`
- `test/ai_circuit_builder_test.dart`

**Modified**
- `lib/community/community_repository.dart` (`createPost` now calls `moderate-post`, returns `PostSubmitResult`)
- `lib/community/community_models.dart` (moderation fields, `PostSubmitResult`, `PostModerationException`)
- `lib/community/community_widgets.dart` (`friendlyError`), `volt_composer_sheet.dart`, `volt_post_card.dart` ("Under review" / "Community & culture" tags)
- `lib/voltSim/voltsim_toolbar.dart` (AI button), `lib/voltSim/voltsim_screen.dart` (open assistant, apply as one undo step)

## Secrets and env vars (Supabase → Edge Functions → Secrets)

| Name | Required | Default / note |
|---|---|---|
| `GEMINI_API_KEY` | yes | from Google AI Studio |
| `GEMINI_MODERATION_MODEL` | no | `gemini-2.5-flash` |
| `GEMINI_ASSISTANT_MODEL` | no | `gemini-2.5-flash` |
| `GEMINI_MODERATION_FALLBACK_MODEL`, `GEMINI_ASSISTANT_FALLBACK_MODEL` | no | tried after a 429 (own quota bucket) |
| `GEMINI_*_THINKING_BUDGET` | no | only sent if set (not every model accepts it) |
| `MODERATION_PER_MIN` / `_PER_DAY` | no | 6 / 60 per user |
| `ASSISTANT_PER_MIN` / `_PER_DAY` / `ASSISTANT_IMAGES_PER_DAY` | no | 8 / 120 / 25 per user |

`SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are injected automatically. Model names and free-tier limits change often: check them in AI Studio and set the model secrets accordingly.

**Free → Paid Tier 1:** enable billing on the Google project behind the key (or swap the key), then raise the quota env vars. No code change.

## Deploy

1. Run `supabase/ai_moderation_and_assistant.sql` in the SQL editor (after the existing SQL files).
2. `supabase secrets set GEMINI_API_KEY=...`
3. `supabase functions deploy moderate-post --no-verify-jwt`
   `supabase functions deploy voltsim-assistant --no-verify-jwt`
   (the functions verify the user's token themselves with `auth.getUser`)
4. `flutter pub get && flutter test && flutter run`

## Behaviour

Moderation routing (`_shared/moderation_policy.ts`):
- core_technical / culture_adjacent, high or medium → **published** (culture posts get a "Community & culture" tag)
- off_topic with high confidence → **rejected** (422, uploaded images deleted)
- any low confidence, medium off_topic, contradictory verdict, or Gemini unavailable after retries → **pending_review** (author sees it marked "Under review")
- every outcome is logged in `volt_moderation_log`.

Owner review: `select * from volt_moderation_queue();` then `select volt_moderation_review('<log_id>', true|false);`. (No admin screen was added.)

Assistant: the app sends the chat, current circuit JSON, a simulation summary, images and a part catalogue generated from the live palettes. The function validates any circuit and asks Gemini to repair errors (up to 2 rounds); the app re-validates with `decodeCircuit`, lays parts out itself, and applies in one undo step. Engine errors after loading are shown with an Undo button.

## Test scenarios

Moderation (post from a course space you are enrolled in):
1. "How do I size the base resistor for a 2N2222?" → published.
2. "My bench setup after a weekend of soldering" → published, tagged culture.
3. "My 5am gym routine" → rejected with a reason; attached images removed from storage.
4. Very short/ambiguous post ("help") → pending_review; check the queue RPC, approve it, it appears.
5. Unset `GEMINI_API_KEY` → post goes to pending_review (`error_review` in the log), no crash.
6. Post 7 times in a minute → 429 message.
7. Direct `insert` into `volt_posts` from the client → denied by RLS.

Assistant:
1. "Build an LED circuit powered from 9 V" → proposal card; Apply; run; LED lights.
2. With a circuit on the canvas: "make R1 2.2k" → diff shows `R1: ohms … → 2200`; unchanged parts stay in place.
3. Run a circuit, ask "why is the output 0 V?" → answer cites the readouts.
4. Attach a clear schematic photo → circuit built, assumptions/warnings listed. Attach a blurry or non-circuit image → warnings, or no change.
5. Apply, then Undo → previous circuit restored.
6. Airplane mode → "No connection" message, text kept in the box.

## Verified vs not verified

Verified: edge-function logic via `node --experimental-strip-types --test supabase/functions/tests/functions_test.ts` (23 passing).
**Not run** (no Flutter/Dart/Deno/Supabase in the build sandbox): the Dart code, the SQL, and live Gemini calls. Run `flutter analyze` and `flutter test` first; expect to fix small compile issues.


## If the assistant is slow or says "The AI took too long"

What was happening: Gemini 2.5 Flash "thinks" before answering and, with no
cap, can think for a long time; and when the first circuit failed validation the
function made up to two more Gemini calls, each with a fresh time budget, so one
request could outlast the app's wait. Now:

* the whole request shares **one** time budget (100 s, `ASSISTANT_DEADLINE_MS`);
  the app waits 115 s, so the server always answers first;
* a **slow attempt is cut at 40 s** (`ASSISTANT_ATTEMPT_TIMEOUT_MS`) and retried;
* after a timeout the retry uses `GEMINI_ASSISTANT_FALLBACK_MODEL` if you set it;
* thinking is capped: 1024 tokens on `gemini-2.5-flash`
  (`GEMINI_ASSISTANT_THINKING_BUDGET`, `0` = off) and level `low` on Gemini 3.x
  Flash models (`GEMINI_ASSISTANT_THINKING_LEVEL` = minimal|low|medium|high).
  Gemini 2.5 takes a budget, Gemini 3+ takes a level; the function sends the
  right one for whichever model it is calling, including the fallback;
* a slow *repair* call no longer throws away the first answer; the user gets
  the reply with "I couldn't produce a circuit that passes the checks".

Recommended one-time setup (own quota bucket + fast on timeouts):

    supabase secrets set GEMINI_ASSISTANT_FALLBACK_MODEL=gemini-3.5-flash-lite
    supabase functions deploy voltsim-assistant
    supabase functions deploy moderate-post     # optional: shares _shared/gemini.ts

About model names (checked against Google's deprecation page, updated
2026-10-22): `gemini-2.5-flash` and `gemini-2.5-flash-lite` are not shut down,
but Google now limits the 2.5 models to accounts that already used them and
recommends `gemini-3.5-flash-lite` or `gemini-3.8-flash` for anything new, so
the 2.5 models may be slower under load. If the assistant is still slow after
this update, try the newer primary model:

    supabase secrets set GEMINI_ASSISTANT_MODEL=gemini-3.8-flash

Model names change often: if the logs ever show "Gemini rejected the request"
with a 404, the model name has been retired; check
https://ai.google.dev/gemini-api/docs/deprecations and set a current one.

Every failed Gemini attempt is now logged (model, kind, status, milliseconds):
Supabase Dashboard > Edge Functions > voltsim-assistant > Logs.
