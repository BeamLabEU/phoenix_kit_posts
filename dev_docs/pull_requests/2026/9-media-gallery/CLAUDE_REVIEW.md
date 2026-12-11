# PR #9 · Use shared MediaGallery for post editing

Reviewed 2026-12-11, after the merge (`9dc4198`), against the code as it stands.

- **BUG - HIGH (already fixed, `73261e1`).** Removing an image did nothing on a
  saved post: the gallery reports FILE uuids, and the handler passed them to
  `detach_media_by_uuid/1`, which looks up the PostMedia primary key. It now
  calls `detach_media(post_uuid, file_uuid)`.
- **BUG - MEDIUM (already fixed, `73261e1`).** A removal alone did not renumber
  the rest, so removing the first image left nothing at `position: 1`, which is
  the featured image. It now renumbers whenever the selection changes.

The handler has no test, though the first bug was silent. Not added here: it is
fixed and unchanged since.
