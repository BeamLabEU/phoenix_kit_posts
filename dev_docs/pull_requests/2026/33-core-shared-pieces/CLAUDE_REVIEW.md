# PR #33: Use core's shared pieces: migration reader and components

- **Author:** mdon
- **Reviewed at:** `0748a66`, 2026-12-31, while open; merged with current `main` (`f3c2085`)
- **Verdict:** good to merge with the fixes below. They are in the merge commit that adds this file.

The PR waited for a core release. Core 3.15.0 has everything it needs (`Migrations.ModuleChain`,
`stat_card variant="plain"`), so the floor moves with the merge.

## Findings

### BUG - MEDIUM: deleting the last page's posts left an empty page with no way back (fixed)

Not new in the PR, but in the pager it replaces. With 21 posts, 20 a page, deleting the one post on page 2 left the list
on page 2: "No posts found", "Create your first post to get started", and no pager, because 20 posts need none.
`?page=999` did the same, with a "Previous" link to page 998. `load_posts/1` now shows the last page for a page past
the end.

### BUG - MEDIUM: the version tests were excluded from every run (fixed)

`needs_unreleased_core` was right while core was unreleased. With 3.15.0 it would have kept the ten tests of the
migration version reader switched off for good. The tag and its exclusion are gone.

### IMPROVEMENT - MEDIUM: the last page could not be reached from the first (fixed)

The new pager offered two pages on either side. It now uses core's `ends`: the first and the last page are always
offered, the current one carries `aria-current`, and the row fits a phone.

### NITPICK: status badges in the table could wrap onto two lines (fixed)

`wrap={false}`, as core advises for table cells. The old markup did not wrap.

### NITPICK: the same badges stayed hand-built on the post page and the groups page (fixed)

### NITPICK: three strings of the old pager stayed in the catalogues (fixed)

### Lock file

The PR's lock conflicts with the newer one on `main`, which has all of its updates or later ones; `main`'s is kept.
`comeonin` is dropped from it: bcrypt_elixir 4.0 no longer uses it, and `mix precommit` failed on the leftover.

## Checked and right

- **Same marker, same version.** `ModuleChain` with `pkpo_schema:` reads every marker form as the old reader did, and an
  unmarked table still reads 0, which this chain needs because core creates the table.
- **A failed read raises.** Core's update and status tasks report it and write no migration. Inside a migration it
  aborts the migration.
- **Prefix rules** are the same function as before (`Helpers.validate_prefix!/1`).
- **Colours, labels and filters** are kept, and every pager link keeps the current filters.

## Core 3.15.0

- Floor `>= 3.15.0 and < 4.0.0`, with the pin test, README and AGENTS.md.
- **PR #30's leftover is done:** the private `viewer_scope/1` is replaced by `PhoenixKit.Mentions.viewer_scope/1`, which
  has the same rule (every role, no deactivated account).
- PRs #28, #29 and #31 need no change for 3.15.0.
- `AGENTS.md` described a schema test that no longer exists; it now names the two that replaced it.

## Not changed

- **NITPICK.** `list_posts/1` and `count_posts/1` are two queries, so a post deleted between them can still give a short
  page. The next click corrects it.

## Tests

Added: a page past the end, deleting the last page's only post, an empty list, first and last page links.
Full suite with a database, on core 3.15.0: 347 tests, 0 failures. `mix precommit`'s checks pass. Not opened in a browser.
