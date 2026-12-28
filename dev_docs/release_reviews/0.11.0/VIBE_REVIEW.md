# Release review: phoenix_kit_posts 0.11.0 — re-check by Mistral Vibe

Written 2026-12-28 by Mistral Vibe, after reading `CLAUDE_REVIEW.md` in this
folder. Range re-reviewed independently: tag `0.10.0`..`89bb972` — the whole
`lib/` diff read hunk by hunk with surrounding context, the changed modules
re-read in full at HEAD for the flows the hunks touch, and the hashtag regex,
the like/dislike locking and the tag-set semantics also exercised directly
through `mix run`. Baseline re-run before any change: `mix test` with the DB
tier up — **301 tests, 0 failures**, matching Claude's claim.

## Verdict on Claude's review

Claude's review is accurate. What I re-verified independently:

- The floor move to `>= 3.14.1 and < 4.0.0` matches the pin comment, the lock
  (phoenix_kit 3.14.1, phoenix_kit_comments 0.11.0, leaf 0.17.2, mdex 0.16.0,
  plug 1.21.0) and `test/core_pin_conformance_test.exs`.
- The hashtag rule behaves as documented — checked by running it, not by
  reading it: `#привет\_мир` (Leaf's escaped underscore) reads as
  `привет_мир`, `#one,#two` splits on the comma, and `[text](#anchor)`,
  `[[Page#Heading]]` and a URL fragment are not tags, while `**#bold**` and
  `(#paren)` are.
- `delete_post/2` cancels the pending job and lowers the tag/group counters
  inside one transaction; the like/dislike paths lock the post row, refuse a
  repeat with `{:error, :already_liked}` / `:already_disliked`, and removal
  deletes every row of the pair and lowers the counter by what was deleted.
- The tag filter never reveals a hidden post: `list_tags/1` takes
  `Access.list_opts/1`, `include_filter_tag/1` re-checks visibility before
  keeping a `?tag=` outside the capped list, and `drop_unknown_tag_filter/1`
  drops anything else back to all posts. The groups page follows the same
  split (`?show=all` / `?show=mine`, `count_posts_by_group/2` with
  `Access.list_opts/1`).
- The editor save flows match the CHANGELOG: a refused save keeps the
  schedule (one transaction via `leaving_schedule/3`), the form shows the
  time as typed, publishing goes through `publish_post/2` (`published_at` +
  `post.published`), a new post that cannot be scheduled or published stays
  a draft and says so, and the tag set is chips + hashtags cut to the limit,
  the limit stopping new tags only.
- `Web.Settings` writes only the `@defaults` keys and only scalar values,
  refuses a number outside its advertised range before writing anything, and
  names the refused setting by its form label.
- The gettext guards hold: every msgid in `lib/` is in `default.pot`, et/ru
  are translated and not fuzzy, and the bulk-select template's `%{count}`
  placeholder survives translation in both catalogues (core's admin JS
  substitutes it from `data-bulk-text-template`).
- The new `.dialyzer_ignore.exs` entry is exactly the Gettext/Expo
  `call_without_opaque` false positive AGENTS.md describes, needed now that
  the catalogues carry `ngettext` plurals.

## Findings (all fixed in the commit that adds this file)

### 1. BUG - HIGH — the prepared tree fails its own release gate: mint 1.12.1 advisory

`mix precommit` on the tree as committed (`89bb972`) stops at `mix hex.audit`:
the locked `mint 1.12.1` (transitive, via core) carries EEF-CVE-2026-155482
(CVE-2026-155482, GHSA-342q-p7p7-qqcm, MEDIUM) — unbounded content-length
values cost CPU on every HTTP/1 body fragment and HTTP/2 response. Every
version before 1.12.2 is affected; 1.12.2 was released the same day as this
review, which is why the earlier gate run was clean. The release procedure
requires `mix precommit` clean, so the prepared release could not be
published as it stood. (Compile, `deps.unlock --check-unused` and every
later step were fine; the audit was the only red step.)

Fixed: `mix deps.update mint` — a lock-only change, 1.12.1 => 1.12.2,
satisfying core's `~> 1.11`. The 0.11.0 CHANGELOG entry now names mint 1.12.2
and tells a host with an older mint locked to `mix deps.update mint` (the
Hex package does not ship `mix.lock`, so the note is what reaches hosts).

### 2. IMPROVEMENT - MEDIUM — the title/subtitle caps hard-code the column width

`Post`'s own comment says a width change is "a chain version (V2+), never a
second hard-coded number anywhere", yet 255 was hard-coded in six places:
`Web.Settings`' `@defaults`, `@integer_ranges` and `column_capped/1`, the
settings template's two `max="255"` attributes, and `Web.Edit`'s two
`int_setting(255)` defaults. A column widened by a future V2 would be
silently neutered — the editor would clamp to the new width while the
settings page still refused to store, and the browser still blocked typing,
anything above 255.

Fixed: all six derive from `Post.column_widths/0` (behaviour identical
today — both widths are 255). The two settings tests that asserted "255"
now derive from `Post.column_widths/0` as well, and a new test renders the
settings form and ties each input's `max` to its own column, so a future
width change fails the code rather than silently passing.

Mutation-checked both directions: with `@column_widths` temporarily at 500
the fixed code and tests pass; with the pre-fix settings files restored at
width 500, exactly the three settings tests fail.

Left on record: the two hint strings ("Maximum characters for post title
(10-255)") still embed the number in the msgid — changing them means new
msgids and et/ru translations, a catalogue change rather than a review fix.

### 3. NITPICK — two stale dependency comments in mix.exs

- phoenix_kit_comments: "0.5 is the line this release is built and tested
  against" — the lock resolves 0.11.0, which itself requires core
  `>= 3.14.1`. Comment corrected to say what the pin admits and what the
  lock resolves.
- leaf: "Match core's Leaf requirement" sat on a `~> 0.15` pin while core
  3.14.1 asks `~> 0.17`. Comment corrected to name the locked 0.17.2.
  Whether to raise the pin itself to `~> 0.17` is the maintainer's call; it
  changes no resolution while core asks `~> 0.17`.

## Seen and left (open items, on record)

- The crafted-event crashes of AGENTS.md's TODO are unchanged: several
  `handle_event` clauses still match one params shape with no fallback (the
  details page's `change_status`, the list's `%{"id" => …}` and bulk events,
  the editor's and group editor's `validate`/`save`, the groups page's id
  events). Left deliberately: the crash costs the sender their own LiveView
  session, every write re-checks permission server-side, and the hardening
  pass is that TODO's own trigger — a change of its own, not a release-review
  fix. This release hardened two more events (`add_tag`, the groups search)
  and made nothing worse.
- `Web.Details` still leaves a schedule and then publishes in two steps, not
  one transaction as the editor does (Claude's open item): a publish failure
  would leave a draft under an error flash.
- The bulk-publish flash counts a winner by the stale in-memory status
  (`when post.status != "public"`); in a race where someone else published
  between load and call the count is off by one. Cosmetic, and the code
  comment says why the guard is there.
- The leaf pin (`~> 0.15`) vs core's `~> 0.17` — see finding 3.

## Gate

Run on the final tree of the fix commit:

- `mix test` (DB tier up): 301 tests, 0 failures at baseline; **302 tests,
  0 failures** after the fixes (one new test, two rewritten to derive).
- `mix precommit`, exit 0, every step read in the output:
  `compile --force --warnings-as-errors` clean; `deps.unlock --check-unused`
  clean; `mix hex.audit` "No retired or security advisory packages found"
  (before the mint bump this step failed on mint 1.12.1 — finding 1);
  `format --check-formatted` clean; `credo --strict` "670 mods/funs, found no
  issues"; `dialyzer` "Total errors: 2, Skipped: 2, Unnecessary Skips: 0" —
  the two Gettext/Expo `call_without_opaque` false positives in `gettext.ex`
  covered by the one ignore entry, no unused filters.
- The settings tests were mutation-checked as described in finding 2.

## Remaining release steps (maintainer) — unchanged from Claude's review

1. `mix hex.publish --yes`
2. `git tag 0.11.0 && git push origin 0.11.0`
3. `gh release create 0.11.0` if the repo keeps GitHub releases.

Not done here and not to be done without the maintainer's explicit word:
publish, tag, GitHub release.
