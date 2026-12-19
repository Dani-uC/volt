# VoltSim is now a shared package

```
volt/                       phone app (unchanged name, entry lib/main.dart)
packages/voltsim/           THE SIMULATOR: canvas, engines, parts, desktop
                            workbench, AI assistant, circuit files (.voltsim)
apps/voltsim_desktop/       desktop app: login, offline account, host adapter
```

Both apps depend on `packages/voltsim` by path, so a fix or a new part made
once ships to both. Nothing in the package imports app code.

## How the package talks to each app: `VoltSimHost`
`packages/voltsim/lib/host/voltsim_host.dart`. Each app calls
`VoltSimHost.install(...)` once in `main()`:

| Needs | Phone (`lib/voltsim_host_app.dart`) | Desktop (`apps/voltsim_desktop/lib/main.dart`) |
|---|---|---|
| Supabase client | app client | its own client, same project |
| Signed-in user | `VoltRepository.currentUserId` | live session, else the remembered user (offline) |
| Upgrade screen | Volt Plus screen | none (button hidden) |
| Share to community | community composer | none (button hidden) |
| Past chats list | on | **off** |
| Account / sign out | (app has its own) | File > Account |

Shared by both (because they live in the package and use the same Supabase
project): cloud circuits, AI assistant + AI credits, accounts.

## Desktop offline rules
* First sign-in needs internet. The user is remembered on the computer.
* After that the app opens with no internet; simulating never needs it.
* AI and cloud saving use the network only when you use them. AI credits are
  counted by the server (edge function), so they stay correct.
* Only "Sign out" forgets the account.

## Files: `.voltsim`
New saves are `name.voltsim`. Same JSON content inside, so older `.json`
circuits still open. Cloud circuits use the same content.

## Language strings
The package has its own strings (`packages/voltsim/lib/l10n/voltsim_*.arb`,
copied from the app's `ai*` keys). Run once: `cd packages/voltsim && flutter pub get && flutter gen-l10n`.
Both apps add `VoltSimLocalizations.delegate` (done in the two `main.dart`s).

## Commands
```
# phone app (from repo root)
flutter pub get && flutter analyze && flutter run

# package tests (simulator, engine, mixed signal)
cd packages/voltsim && flutter pub get && flutter gen-l10n && flutter test

# desktop app, first time only: create the runner folders (see DESKTOP_BUILD.md)
cd apps/voltsim_desktop && flutter create --platforms=linux,windows,macos . && flutter pub get
flutter run -d linux
flutter build linux --release
```
(`flutter create .` keeps the existing `lib/` and `pubspec.yaml`. If it
overwrites `lib/main.dart` with the counter demo, restore it from this zip.)
