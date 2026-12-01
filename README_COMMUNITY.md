# Volt Community, Instructor Verification & Admin Panel

## 1. Database (Supabase)
1. SQL Editor -> run `supabase/volt_community_and_verification.sql` (after `schema.sql` and `lessons_admin.sql`). Safe to re-run.
2. Authentication -> Providers -> Email: keep **Confirm email** on (the owner check requires a confirmed `volt.circuits@gmail.com`).
3. Sign in once in the app as `volt.circuits@gmail.com`, then re-run the last block of the SQL (section 10) if you signed up after running the migration. That makes you `role = 'admin'`.

## 2. Flutter
```
flutter pub get
```
New dependencies: `cached_network_image`, `image_picker`, `image`, `url_launcher`.

Platform setup:
- iOS `Info.plist`: add `NSPhotoLibraryUsageDescription` (image_picker).
- Android: nothing extra for the gallery picker.

## 3. What was added
| Area | Files |
|---|---|
| Data | `lib/community/community_models.dart`, `community_repository.dart`, `community_constants.dart`, `image_tools.dart` |
| UI | `community_hub_screen.dart` (Feed / Leaderboard switch), `post_list_view.dart`, `volt_post_card.dart`, `volt_composer_sheet.dart`, `volt_thread_view.dart`, `course_space_screen.dart`, `instructor_application_screen.dart`, `community_widgets.dart` |
| Admin | `lib/admin/admin_panel_screen.dart` |
| Edited | `home_shell.dart` (tab renamed Community), `leaderboard_screen.dart` (`showTitle`), `lesson_player_screen.dart` ("Ask in Community"), `profile_screen.dart` (Apply + Admin Panel entries), `pubspec.yaml` |

## 4. Owner email
`volt.circuits@gmail.com` lives in two places: `kOwnerEmail` in `lib/community/community_constants.dart` (decides whether the Admin Panel entry shows) and `public.is_owner()` in the SQL (the real enforcement, via `auth.jwt() ->> 'email'`). Change both together.

## 5. Behaviour notes
- Anonymous posts: clients never read `volt_posts` directly (RLS shows only your own rows). Everyone reads through `volt_feed_view`, which masks name, avatar, badge and author id.
- Accept Answer: only verified instructors (and admins) can accept, enforced by `volt_set_accepted_answer()`. Post authors cannot.
- Instructors can create courses / modules / lessons they own (RLS); your `is_admin` account keeps full access. The in-app lesson editor is still admin-only; instructor authoring UI is not part of this change.
- Existing lessons are moved into a seeded "Volt Fundamentals" course and every user is enrolled in it. New lessons saved from your admin screens join that course automatically.
- The offline dev session (`dev@volt.test`) uses in-memory sample community data; applications and the Admin Panel need a real account.
