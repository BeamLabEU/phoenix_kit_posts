# Release review: phoenix_kit_posts 0.10.0

Prepared 2026-12-20 by Claude (Opus 5.5). Range reviewed: tag `0.9.0`..the
release commit (`46445f3` through `fc25653`, plus the release commit itself).
This file is for another agent to re-check the work; every claim lists how to
verify it.

## Status

| Step | State |
|------|-------|
| Floor raised to `phoenix_kit >= 3.13.0 and < 4.0.0` | done |
| `@version` 0.9.0 → 0.10.0, CHANGELOG entry | done |
| `mix precommit` | clean |
| Full suite with the DB tier (`PGDATABASE=beamlab_test PGPOOL=8 mix test`) | 194 tests, 0 failures |
| Commit + push to `main` | done: `15285a7` "Bump version to 0.10.0" (floor, version, CHANGELOG, query-param fix, tests); `d03480e` dev_docs layout to match core (this file moved here) |
| `mix hex.publish`, tag `0.10.0`, GitHub release | **NOT done**: awaiting the maintainer's go-ahead |

## 1. Core floor 3.10 → 3.13

The range between 0.9.0 and this release had already moved the pin to
`>= 3.11.0` (commit `fc25653`, for Leaf 0.15). Raised to `>= 3.13.0 and < 4.0.0`.
Reasons, from core's CHANGELOG (`deps/phoenix_kit/CHANGELOG.md`):

- 3.11: the first core that admits Leaf `~> 0.15` (core's own pin is `~> 0.15`,
  `deps/phoenix_kit/mix.exs`).
- 3.12: "Edit pages show the record name in the header": `page_heading` /
  `page_heading_path`, which `Web.Edit` and `Web.GroupEdit` assign since
  `46445f3`. On 3.11 those assigns would be silently ignored. **This made the
  3.11 floor too low for the code already on `main`.**
- 3.13: orphan-file check applies `file_references/0` to tables outside
  `public` (this module supplies `file_references/0`); hidden admin pages light
  their `parent:` tab (the module's hidden CRUD tabs carry `parent: :admin_posts`).

Files touched: `mix.exs` (pin + comment), `README.md`, `AGENTS.md` (also the
`~> 3.13.0` example), `test/core_pin_conformance_test.exs` (moduledoc restored
to explain the three-segment trap, `@must_admit` 3.13.0/3.13.1/3.14.0/3.99.9,
`@must_reject` adds 3.10.0, 3.11.0, 3.12.0, 3.12.9).

Verify: `grep -rn "3\.1[01]\.0" mix.exs README.md AGENTS.md` shows only the
reject list's context; `mix.lock` holds `phoenix_kit` 3.13.0; the test
migration log shows V239→V241 applied.

## 2. Review of the changes since 0.9.0

| Commit | Change | Verdict |
|--------|--------|---------|
| `46445f3` | Edit pages: `page_title` "Edit <name>", `page_heading` (+ path for posts), crumbs trimmed | OK. msgids `Edit %{name}`, `Untitled` translated in et/ru. Needs core ≥ 3.12 → covered by new floor. Tested by `test/integration/edit_titles_test.exs`. |
| `7254786`, `e3175a4` | `put_owner/2` stringifies keys before adding `"user_uuid"` (`create_post/2`, `create_group/2`) | OK. Overwrites any caller-supplied owner. `test/integration/create_attrs_test.exs`. |
| `881c998` | Group save → groups list; "View Posts" → `/admin/posts?group=<uuid>` | OK. Old target had no route. |
| `8bfec72` | `:group_uuid` filter (subquery), `drop_unknown_group_filter/1`, pager keeps filters, count includes visibility, `user_uuid` dropped from form params, visibility kept on refused group save, `actor_opts/2` forwards `:acting_user_uuid` / `:impersonated_by_uuid` | OK. Filter only honours groups in `@groups` (`Access.group_list_opts/1`), so hidden boards are not probed. Tests: `post_list_filters_test.exs`, `form_ownership_test.exs`, `activity_actor_test.exs`. |
| `e3175a4` | `list_user_groups/2` honours `:search` (ILIKE on name/description, blank = none) | OK. `group_search_test.exs`. Note: `%`/`_` in the term are not escaped, same as the existing post search; not a security issue (parameterised), only matches wider. Left as is. |
| `e1a514d` | `phx-submit` on the posts and groups search forms | OK. |
| `fc25653` | Lib upgrades; Leaf `~> 0.15`; `html_mode={true}` on the post editor; CSP doc trims; editor CSP test asserts `data-deny-html-mode="false"` | OK. Leaf 0.15 made the HTML tab opt-in (`deps/leaf/CHANGELOG.md`); opting in keeps prior behaviour. HTML typed there still renders through MDEx + `HtmlSanitizer.sanitize/1` on the details page. |

### Fixed in this release commit

- **Crash on a malformed posts-list query string** (pre-existing, in code this
  range touched): `apply_params/2` did `String.to_integer(params["page"])`, so
  `?page=abc` raised `ArgumentError`, `?page=0`/`-3` produced a negative
  OFFSET, and a non-string value (`?search[]=x`) reached `String` functions.
  Now `string_param/3` (non-binary → default) and `page_param/1` (not a
  positive integer → 1) in `lib/phoenix_kit_posts/web/posts.ex`.
  Tests: two new cases in `test/integration/post_list_filters_test.exs`
  ("malformed query strings"). Verified they FAIL on the previous
  `posts.ex` (2 failures, `ArgumentError`) and pass now.

### Checked, no change needed

- Gettext: the four source guards in `test/phoenix_kit_posts_test.exs` pass;
  the new msgids are in `default.pot` and translated in et/ru.
- `phoenix_kit_comments` `~> 0.5` admits the locked 0.10.0.
- Leaf 0.16 adds `locale` and its own catalogues; with no `locale` it follows
  the host's Gettext locale, which is what the admin pages want. Not passed.
- No new inline `<script>`/`<style>`; `csp_inline_tags_test.exs` and
  `editor_csp_test.exs` pass.

### Open items (not release-blocking)

- `Web.Groups` lists only the viewer's own groups (`list_user_groups/2`)
  although AGENTS.md says the groups page shows own + public boards via
  `Access.group_list_opts/1`; that sentence matches the posts list's Group
  dropdown, not the Groups page. Worth a doc wording fix or a product decision.
- `Web.Groups`'s `delete_group` checks ownership by `user_uuid` equality, not
  `posts.manage_all`; consistent with "posts go only into the viewer's own
  boards", but different from posts. Pre-existing.
- The et/ru TODOs in AGENTS.md (six untranslated msgids) still stand.

## 3. How to re-check

```bash
git show --stat 15285a7                    # release commit contents
git show --stat d03480e                    # dev_docs layout (docs only, no code)
git diff 0.9.0..HEAD -- lib mix.exs test   # whole reviewed range
mix precommit
PGDATABASE=beamlab_test PGPOOL=8 mix test  # without PGDATABASE the :integration tier is skipped silently
```

## 4. Remaining release steps (maintainer)

1. `mix hex.publish --yes`
2. `git tag 0.10.0 && git push origin 0.10.0` (bare tags; `source_ref` in `mix.exs` is `@version`)
3. `gh release create 0.10.0` with the CHANGELOG entry, if the repo keeps GitHub releases (`gh release list`).

## 5. Second pass, 2026-12-21: Vibe's fixes (`8a41a4d`)

Read the whole diff of `8a41a4d` against `5c540f8`. No findings.

- The new save guards do not block creation: `Web.GroupEdit` assigns a new
  group as `%{uuid: nil, user_uuid: current_user.uuid}`, so the ownership
  check passes; `Web.Edit` skips its check when the post has no uuid. Checked
  by reading; no test drives a new-group save through the LiveView event.
- The post guard uses `Access.can_manage_post?/2`, the same rule as the
  form's load, so a `posts.manage_all` holder can still save.
- `mix precommit` clean; full suite with the DB tier: 199 tests, 0 failures.
- The CHANGELOG did not mention these fixes; added, and the entry is dated
  2026-12-21.
