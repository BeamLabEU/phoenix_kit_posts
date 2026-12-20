# Release review: phoenix_kit_posts 0.10.0 — re-check by Mistral Vibe

Written 2026-12-20 by Mistral Vibe, after reading `CLAUDE_REVIEW.md` in this
folder. Range re-reviewed independently: tag `0.9.0`..`5c540f8`
(`git diff 0.9.0..HEAD -- lib mix.exs test`), every changed file read in full
with its surroundings, not just the hunks. Baseline re-run here:
`mix test` with the DB tier up — **194 tests, 0 failures**, matching Claude's
claim.

## Verdict on Claude's review

Claude's review is accurate. Every claim I re-verified held:

- The floor reasons (3.11 Leaf 0.15, 3.12 `page_heading`, 3.13
  `file_references/0` under a non-`public` prefix) match the comment on the
  pin in `mix.exs` and the `@must_admit` / `@must_reject` lists in
  `test/core_pin_conformance_test.exs`; `mix.lock` holds `phoenix_kit`
  3.13.0, `leaf` 0.16.0 (satisfies the new `~> 0.15` pin, which is core's
  own), `phoenix_kit_comments` 0.10.0.
- The new msgids `Edit %{name}` and `Untitled` are in `default.pot` and
  translated in `et`/`ru`.
- The pager count now includes `Access.list_opts/1`'s visibility (read in
  `Web.Posts.load_posts/1`), `put_owner/2` stringifies keys before adding
  the owner, and `actor_opts/2` forwards `:acting_user_uuid` /
  `:impersonated_by_uuid` — core's `PhoenixKitWeb.Actor.opts/1` documents
  that `Activity.log` merges both into metadata.
- `html_mode={true}` matches Leaf 0.15's opt-in HTML tab; content still
  renders through MDEx + `HtmlSanitizer.sanitize/1` on the details page.

## Findings (all fixed in this re-check, in the commit that adds this file)

### 1. BUG - MEDIUM — the posts list's `filter` event still crashed on crafted params

The release commit hardened `apply_params/2` against malformed query
strings, but the same client-supplied values arrive through
`handle_event("filter", …)` unhardened: `String.trim(query || "")` raised
`FunctionClauseError` on `search[query][]=x`, and a non-string filter value
(`filter[type][]=x`) reached `URI.encode_query/1`. Reproduced with a test
before fixing (stacktrace through `web/posts.ex:113`).

Fixed in `lib/phoenix_kit_posts/web/posts.ex`: the search query is accepted
only when binary, and only string filter values are merged. Tests:
`test/integration/post_list_filters_test.exs`, new `describe "malformed
event params"` — verified to FAIL on the pre-fix code and pass after.

### 2. BUG - MEDIUM — the groups page's `search` event crashed on crafted params

`Web.Groups` had a single `handle_event("search", …)` clause matching only
`%{"search" => %{"query" => query}}`: any other shape raised
`FunctionClauseError`, and a non-string query reached `String.trim/1` in
`maybe_search_groups/2` via `load_groups/1`. Reproduced before fixing
(stacktrace through `phoenix_kit_posts.ex:1869`).

Fixed in `lib/phoenix_kit_posts/web/groups.ex`: an `is_binary(query)` guard
plus a fallback clause that ignores any other shape. Tests:
`test/integration/group_search_test.exs`, "a search event with a malformed
payload does not crash the page" — verified to FAIL before, pass after.

### 3. IMPROVEMENT - MEDIUM — the save events did not re-check permission

AGENTS.md states "Every write `handle_event` re-checks", but
`Web.Edit`'s and `Web.GroupEdit`'s `save` events relied solely on the
load-time check in `handle_params`. Not exploitable today — the assign is
stamped only after the check and neither LiveView `push_patch`es — but the
documented rule and the code disagreed, and a future change that assigns
the record elsewhere would silently open the hole.

Fixed: `Web.Edit.save` re-checks `Access.can_manage_post?/2` (new posts,
uuid nil, skip the check — the owner is server-set anyway);
`Web.GroupEdit.save` re-checks `user_uuid` equality, mirroring its
load-time rule (groups stay own-only, no `posts.manage_all` override).
`test/integration/form_ownership_test.exs` sockets now carry a real
`Scope` (the guard reads it), and two new tests drive a save against a
socket holding another user's post/group — both verified to FAIL with the
guards reverted and pass with them.

### 4. NITPICK — AGENTS.md's groups wording was ambiguous (Claude's open item)

"the list page shows only the viewer's own boards and public ones" read as
if it described the Groups page, which in fact lists only the viewer's OWN
boards (`list_user_groups/2`). Reworded in `AGENTS.md` to name both pages
and the Groups page's own-only edit/delete rule explicitly. The own-only
rule itself is left as is — a product decision, now documented rather than
ambiguous.

## Open items (not fixed here, on record)

- Most `handle_event` clauses in the six LiveViews still match one params
  shape with no fallback, and `Web.GroupEdit`'s save has no rescue (the post
  editor's save has one): a crafted payload can still crash those events.
  Recorded as a TODO in `AGENTS.md` with its trigger — a hardening pass over
  the remaining events. Findings 1 and 2 fixed the two events this range
  touched; the rest are pre-existing and site-wide.
- The et/ru TODOs (six untranslated msgids) still stand.
- `Web.Groups` edit/delete being own-only (no `posts.manage_all`) is now
  documented as deliberate; if that is not the intent, it is a product
  decision to revisit, not a bug to patch silently.

## Gate

Run on the final tree of the fix commit:

- `mix test` (DB tier up): 194 tests, 0 failures at baseline; **199 tests,
  0 failures** after the fixes (5 new tests).
- `mix precommit` (`compile --force --warnings-as-errors` +
  `deps.unlock --check-unused` + `mix hex.audit` + `format --check-formatted`
  + `credo --strict` + `dialyzer`): clean — compiles with no warnings,
  credo found no issues, dialyzer 0 errors, hex.audit found no retired or
  advisory packages.
- Every new test was verified to FAIL with its fix reverted (the two crash
  tests against the pre-fix event handlers, the two re-check tests against
  the pre-guard save events) and to pass with it.

## Remaining release steps (maintainer) — unchanged from Claude's review

1. `mix hex.publish --yes`
2. `git tag 0.10.0 && git push origin 0.10.0`
3. `gh release create 0.10.0` if the repo keeps GitHub releases.

Not done here and not to be done without the maintainer's explicit word:
publish, tag, GitHub release.
