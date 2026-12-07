-- Lets the lesson-media bucket accept SVG drawings (run once in the SQL editor).
-- Existing pictures and policies are untouched.
update storage.buckets
set allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'image/svg+xml']
where id = 'lesson-media';
