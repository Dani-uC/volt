# Volt: courses, roles, XP, pictures

## 1. Run the database update (once)

Supabase -> SQL Editor -> paste and run `supabase/volt_structure_roles_xp.sql`
(after schema.sql, lessons_admin.sql, volt_community_and_verification.sql and
ai_moderation_and_assistant.sql; run this one LAST, it replaces `volt_can_post()`).
It is safe to re-run. It:

- puts every existing lesson into a course AND a module (default course
  "Volt Fundamentals", module "Getting started"), then makes `course_id` and
  `module_id` NOT NULL, so a lesson can never again exist outside a module;
- makes lesson order unique per course (it was global);
- enrols every user in the default course, and auto-enrols a student the first
  time they post in a course space: `volt_can_post()` (used by the
  `moderate-post` Edge Function) now enrols them instead of answering
  "Join this course space before posting", which was the post error;
- rewrites `complete_lesson`: awards the lesson's own XP (capped at 100),
  updates `level` (600 XP per level), only counts PUBLISHED lessons of the SAME
  course as prerequisites, and returns what it awarded;
- lets users set `avatar_url` (only to a file in their own folder);
- creates the `lesson-media` storage bucket for pictures inside lessons.

## 2. Who can do what

| Role | How you get it | Can do |
|---|---|---|
| Owner | confirmed email `volt.circuits@gmail.com` | everything: all courses/lessons, Admin Panel (applications, reports) |
| Admin | `profiles.is_admin = true` | all lessons, no Admin Panel (keep this for yourself only) |
| Professional | owner approves an instructor application | create courses, modules and lessons; edit/publish/delete only their own; upload lesson pictures |
| Student | default | learn, post, comment |

Profile -> top-right shield icon opens "Admin · Lessons" (owner/admin: every
lesson) or "Professional · My lessons" (own lessons only). The Admin Panel is
owner-only.

## 3. Creating lessons

Lesson editor / Upload JSON both start with COURSE and MODULE. Pick existing
ones or create them on the spot ("+ Create a new course" also asks for its first
module). A lesson cannot be saved without both.
