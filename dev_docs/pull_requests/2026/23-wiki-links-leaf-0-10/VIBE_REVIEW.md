# PR #23 · Wiki links in the post editor, and Leaf 0.10 as a direct dependency

Scope reviewed: the merge `0f335de` (commits `771ccca` wiki links in the editor,
`f3f19bc` direct Leaf pin) plus the follow-up on main `ed90a8e` ("Fix wiki-link
handling in the post editor and render wiki links on the post page"), which is
the same feature area: `resolve_wiki_targets/2`, the `{:leaf_resolve_links, …}`
and `{:leaf_link_clicked, …}` handlers in `Web.Edit`, the MDEx AST rewrite in
`Web.Details`, the `PhoenixKitPostsLinkOpener` hook in the bundle, and
`test/integration/wiki_links_test.exs`.

## Findings

- **BUG - MEDIUM (fixed).** `Web.Edit.handle_info/2` had clauses for exactly
  five Leaf notifications (`leaf_changed`, `leaf_resolve_links`,
  `leaf_link_clicked`, `leaf_insert_request`, `leaf_mode_changed`). Leaf 0.13.x
  can send ~19 (`{:leaf_suggest, …}`, `{:leaf_flushed, …}`, `{:leaf_focus, …}`,
  `{:leaf_submit, …}`, … — its own moduledoc lists them), and any of them
  reaching the page crashed the editor LiveView with a `FunctionClauseError`.
  One is reachable today by a forged `phx-target`ed `suggest` client event;
  the rest arrive the day the open-ceiling Leaf dependency (`< 1.0.0`) starts
  sending a new one. Fixed with a final catch-all clause
  (`handle_info({msg, _}, socket) when is_atom(msg)`), matching the module's
  existing `:editor_*` catch-alls; locked by a test that feeds
  `{:leaf_suggest, …}` to the view.
- **BUG - MEDIUM (fixed).** `resolve_wiki_targets/2` capped the NUMBER of
  targets (200) but not their SIZE: every client-supplied target was sent to
  Postgres as an `IN`-list parameter, so one forged `resolve_links` event
  could ship megabytes per target as query params. Fixed by bounding each
  (heading-stripped) name at `3 * max(slug, title column widths)` — a value
  longer than that can never equal a `varchar(n)` slug or a `lower(title)`
  (full case mapping can triple the byte length), so it answers `nil` without
  reaching the database. The bound is derived from `Post.column_widths/0`,
  not a second hard-coded number. Locked by a test (over-long target → `nil`,
  normal target in the same call still resolves).
- **IMPROVEMENT - LOW (fixed).** The Ctrl/Cmd-click handler re-resolved the
  target server-side (good — the payload's `href` is client-supplied and is
  ignored), but for a missing target it pushed the RAW client target into the
  `phoenix-kit-posts:open-url` event's `?title=` query. The prefill name is now
  clamped to `Post.column_widths().title` — the same clamp the new-post form
  applies — so the pushed event never carries an oversized string. Locked by a
  test (1000-char target → 255-char prefill).
- **NITPICK (fixed).** The comment above `@max_wiki_targets` said a target
  past the cap "is answered as missing" while the function leaves those
  entries out of the returned map; wording aligned with the doc.

## Verified correct, no change

- Slug match wins over another post's title; oldest post wins a shared title
  (`order_by inserted_at, uuid` + `Map.put_new/3`); `#heading` stripped;
  `Access.list_opts/1` on every path, so a link never reveals another user's
  draft (asserted in the tests for both the editor reply and the details page).
- `Web.Details.__render_content__/2` rewrites `MDEx.WikiLink` nodes in the AST
  (code spans untouched), renders with `unsafe: true`, then passes through
  `HtmlSanitizer.sanitize/1` — the sanitizer is still the last word.
- The JS opener only opens same-origin paths (`/` but not `//` or `/\`), and
  nulls `opener`; the click handler never navigates the editor's own tab.
- `?title=` prefill is trimmed, clamped to the title column and URL-encoded;
  the new-post `handle_params` reads it.
- The missing-target tooltip msgid is in `priv/gettext/default.pot` (the
  source-level gettext guard passes), and every touched LiveView keeps
  `use Gettext, backend: PhoenixKitPosts.Gettext` directly under
  `use PhoenixKitWeb, :live_view`.
- The direct Leaf pin (`>= 0.10.1 and < 1.0.0`) is declared because core's own
  pin still admits 0.4–0.9; the floor comment in `mix.exs` states why 0.10.1.

## Gate

After the fixes: `mix compile --warnings-as-errors` clean, `mix format`,
`mix credo --strict` (no issues), full suite 163 tests / 0 failures against
PostgreSQL, `mix precommit` (incl. `hex.audit`, `dialyzer`) green.
