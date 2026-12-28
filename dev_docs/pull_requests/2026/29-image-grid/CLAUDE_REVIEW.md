# PR #29: Let the post editor add several images at once, as one image grid like Publishing's

- **Author:** alexdont
- **Reviewed at:** `c62a894`, 2026-12-28, merged with current `main` (`ecf58c6`)
- **Verdict:** good to merge with the fixes below. The first one had to be fixed before a release.

## What was checked

- **Output is still sanitized.** The grid's HTML goes through MDEx and `HtmlSanitizer` like the rest of the body; image
  sources are limited to http(s) and site paths, and attribute values are escaped.
- **The markup is Publishing's**, with the same `large` rendition. A size that does not exist yet is answered with a
  stand-in by core's file route.
- **Leaf 0.17.2** (the locked version) sends `insert_request` for the image button once `upload_handler` is set, and
  knows `preserve_tags`, `media_url` and `insert_markdown`.
- **Tailwind classes are literals** in a file the host scans (`css_sources/0`).

## Findings

### BUG - HIGH: pictures in a grid counted as unused files (fixed)

A grid stores a picture as `<Image file_uuid="…"/>`. `FileReferences` looked for body pictures only by their
`/file/<uuid>/` URL, so core's orphan check did not see them as used, and "delete orphaned files" could delete pictures
a post still shows. A reference condition for `file_uuid="…"` is added.

### BUG - MEDIUM: a `#` in a file name became a hashtag of the post (fixed)

The description comes from the file name and is part of the content, and tags are read from the content: "sale
#summer.jpg" would have tagged the post "summer". `#` is now left out of the description.

### NITPICK: code blocks were not found the way Markdown finds them (fixed)

An indented code block had its `<Grid>` drawn instead of shown; one closed by a longer line, or a line starting with
inline code in three backticks, hid every grid after it.

### NITPICK: a description with a blank line in it broke the grid's HTML apart (fixed)

Only possible in hand-written Markdown. The result was still sanitized.

### NITPICK: a comment had moved to the end of `edit.ex` (fixed)

### Accepted

A person who knows a file's uuid can write it into a grid by hand, and the page signs a link to it. Publishing's grid
does the same, uuids are not guessable, and files in private libraries refuse such a link.

## Tests

Full suite on a fresh database: 330 tests, 0 failures. `mix precommit` passes. New tests cover each fix but the moved
comment and were seen failing without them. Not opened in a browser in this review; the author did in a dev app,
before these fixes.
