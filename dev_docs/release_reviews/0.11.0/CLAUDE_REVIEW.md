# Release review: phoenix_kit_posts 0.11.0

Prepared 2026-12-28 by Claude (Opus 5.6). Range: tag `0.10.0`..the commit that
adds this file. Written for the agent that checks the release next.

**Not done, waiting for the maintainer:** `mix hex.publish --yes`, the `0.11.0`
tag, the GitHub release.

The range is PR #28 with its review fixes (`761eccd`), the core floor move to
3.14.1 and two lock refreshes. PR #28 has its own review in
`dev_docs/pull_requests/2026/`; this one re-read the whole diff of `lib/`.

## Found and fixed here (`8d10380`)

- **BUG - MEDIUM.** `#привет_мир` typed in the editor made the tag `привет`.
  Leaf escapes an underscore unless an ASCII letter or digit stands on both
  sides of it (`WORD_CHAR` and `escapeInlineMarkdown` in
  `deps/leaf/priv/static/assets/leaf.js`), so the saved Markdown holds
  `#привет\_мир` and `parse_hashtags/1` stopped at the backslash. `\_` is now
  read as an underscore.
- **BUG - LOW.** `#one,#two` made one tag; 0.10.0 made two. The rule that a
  hashtag follows whitespace, `(`, `*` or `~` now includes a comma.
- **IMPROVEMENT - MEDIUM.** The editor's content counter stayed at the length
  the post was loaded with. That length is now a limit that refuses a save, so
  the counter follows the typed content.
- **NITPICK.** A refused setting was named by its key (`posts_per_page`); it is
  now named by the label on the form. PR #28's review had left this open.

Tests: `tags_and_reactions_test.exs`, `editor_limits_test.exs`,
`editor_save_test.exs`.

## Seen and left

- A scheduled post whose time has passed cannot be saved from the editor with
  the status still "Scheduled": core's `ScheduledJob.create_changeset/2` refuses
  a past time. The flash gives the reason. It happens in the minute before the
  sweep runs, or when the editor was opened before the post went out.
- `Web.Details` leaves the schedule and then publishes in two steps, not one
  transaction as the editor does. If publishing failed, the post would be a
  draft; the flash says the status change failed.
- A `#` straight after a quote, a slash or a bracket (`"#tag"`) is no longer a
  tag, as it was in 0.10.0. Quotes stay out because raw HTML in a post holds
  `href="#anchor"`.
- The tag box ignores a name past `posts_max_tags` without a message; the
  counter beside it shows the limit.

## Why 0.11.0

New functions and pages, a higher core floor, and changed return values for a
repeated like. No migration: `PhoenixKitPosts.Migrations` is untouched.

## Gate

On the release tree: every step of `mix precommit` passes (run one by one, not
through the alias), and all 34 test files pass with PostgreSQL, 301 tests, 0
failures, run as three separate groups. Nothing was checked in a browser.

`mix test` without `PGDATABASE` skips the integration tier and still exits 0.
Use `PGDATABASE=beamlab_test PGPOOL=8 mix test` in this workspace.
