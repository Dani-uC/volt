# Volt localization (en, fr, es, pt, ja, de)

## What is in place

| Area | Status |
|---|---|
| Flutter `gen-l10n` setup (`l10n.yaml`, `flutter_localizations`, `intl`, six ARB files) | Done |
| Device-language detection on first launch, English fallback | Done |
| Manual selector (native names) in Settings, instant switch, persisted, never overridden by detection | Done |
| Bottom navigation, Settings screen, Login / Sign-up / Reset-password dialog | Localized |
| Lesson player: quiz feedback, hearts / quit / not-passed dialogs, hints, buttons, save errors | Localized |
| Circuit lab, Leaderboard, Learn path messages, Notification settings, Delete account | Localized |
| AI ChatSpace sheet: header, suggestions, proposals / apply / undo, mic and voice messages, chat history, relative times | Localized |
| AI assistant answers in the selected language (circuit JSON, units, labels untouched) | Done (needs edge function deploy) |
| AI offline / sign-in errors in the selected language | Done |
| Database for translated courses, modules and lessons (+ structure guard, RLS) | Done (needs SQL run) |
| App loads translated titles and lesson text, English fallback per lesson | Done |
| Tooling to extract, validate and load lesson translations | Done (`tool/lesson_i18n.py`) |
| **Remaining UI strings** (VoltSim panels / toolbar / component names, Community feed + composer, Profile, Badges, Onboarding, Privacy policy text, instructor application) | **Not yet localized** |
| Admin / instructor editor screens | Intentionally English for now (authoring tools, not learner-facing) |
| **Translated lesson content** | **No lesson is translated yet** (see below) |

Nothing here has been compiled or run on a device (no Flutter SDK in my sandbox).
The SQL migration was tested on PostgreSQL 16 against stubbed Supabase objects.

## Apply

1. `flutter pub get`
2. `flutter gen-l10n` (also runs on `flutter run`/`build` because `generate: true`)
3. Delete `lib/l10n/app_localizations.dart` if your copy still has it (the old hand-written stub; it was unused and would clash with the generated class).
4. Supabase SQL editor: run `supabase/volt_localization.sql` (safe to re-run).
5. `supabase functions deploy voltsim-assistant`

## Add or change UI text

Add a row to a module in `tool/i18n_*.py` (one row per key, one column per language: en fr es pt ja de; `PLACEHOLDERS` declares `{name}` types), run
`python3 tool/gen_arb.py`, then use `AppLocalizations.of(context).key`.
Outside widgets (services) use `lookupAppLocalizations(localeController.locale)`.
Never translate identifiers, DB columns, API parameters, units or engine internals.

## Add a language

1. Add it to `kVoltLanguages` (`lib/localization/locale_controller.dart`).
2. Add a column in `tool/gen_arb.py` and an entry in `LOCALES`.
3. Add it to `ASSISTANT_LANGUAGES` in `supabase/functions/_shared/assistant_prompt.ts`.
4. Insert translation rows. No schema change.

## Lesson translation design

`courses`, `modules`, `lessons` stay canonical (English + circuits, answers, scoring,
order, XP, progress). Translations are separate rows in `course_translations`,
`module_translations`, `lesson_translations` keyed by `(parent id, locale)`.

`lesson_translations.content` is a text-only overlay (shape in
`lib/lessons/lesson_localizer.dart`). The app takes circuits, correct-answer indices,
step types and scoring from the English lesson and only swaps text, so a translation
cannot change simulation or grading. A database trigger rejects overlays whose
step / option / token / item counts differ from English. `status` is `draft` or
`published`; learners only see published rows; a missing row falls back to English.
`translated_from` vs `lessons.updated_at` flags translations that went stale after an
English edit (`lesson_languages()`).

Workflow per lesson (fits the existing chat-based lesson writing):

```
python3 tool/lesson_i18n.py extract lesson.json > fr.json   # translate the strings
python3 tool/lesson_i18n.py check lesson.json fr.json        # structure check
python3 tool/lesson_i18n.py sql <lesson_id> fr fr.json "Titre" --publish   # run in SQL editor
```

Quiz rules: keep option order (answers are indices); for fill-in-the-blank translate
`tokens` and `answer` together.

## Known gaps

* Circuit-task check descriptions (e.g. "any Resistor") are built in Dart in English.
* Text baked into SVG lesson images needs a per-language image (`image` may be overridden in the overlay).
* Admin screen for editing translations does not exist yet (use the tool + SQL).
* `profiles.preferred_locale` (language for push notifications) is not added.
