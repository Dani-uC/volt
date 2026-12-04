/// App owner. Only this (confirmed) email sees the Admin Panel. The same
/// address is enforced server-side in `public.is_owner()`
/// (supabase/volt_community_and_verification.sql) via `auth.jwt() ->> 'email'`,
/// so changing it here alone is cosmetic: change it in both places.
const kOwnerEmail = 'volt.circuits@gmail.com';

/// Storage buckets (created by the migration).
const kAttachmentsBucket = 'volt-attachments'; // public: community images
const kInstructorDocsBucket = 'instructor-docs'; // private: verification docs
const kLessonMediaBucket = 'lesson-media'; // public: pictures inside lessons

/// Student image limits.
const kMaxPostImages = 4;
const kMaxImageWidth = 1080;
const kTargetImageBytes = 400 * 1024; // < 400 KB after compression

/// Canvas pictures stay PNG (sharp lines) up to this size, else JPEG.
const kTargetCircuitPngBytes = 600 * 1024;

/// Signed URLs for credential documents live this long (seconds).
const kSignedUrlSeconds = 120;

/// Shape (width / height) of the picture window in a post card. The crop
/// editor uses the same shape, so the frame you drag is exactly what the feed shows.
const double kPostImageAspect = 4 / 3;
