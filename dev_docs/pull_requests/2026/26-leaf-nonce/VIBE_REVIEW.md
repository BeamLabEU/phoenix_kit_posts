# PR #26 · Fix the post editor's Leaf render passing no CSP nonce

Scope reviewed: `bfa972f` + merge `02a4c1a` — the new `PhoenixKitPosts.Web.CSP`
feature-detection wrapper, the `<.live_component module={Leaf}>` render in
`web/edit.html.heex` with `script_nonce`/`style_nonce`, the removal of the
`import Leaf, only: [leaf_editor: 1]`, the lint test extensions in
`test/csp_inline_tags_test.exs`, the new `test/integration/editor_csp_test.exs`,
and the lock/README touch-ups in the merge.

## Findings

No defects found. Verified specifically:

- `Web.CSP.nonce/1` reaches core's `PhoenixKitWeb.CSP` (core 3.10) only through
  `Code.ensure_loaded?/1` + `function_exported?/3` + `apply/3`, so the module
  still compiles against the 3.5.0 floor; `nil`/empty answers collapse to
  `nil`. The template passes `script_nonce={… || ""}` (a string to Leaf) and
  `style_nonce={…}` (`nil` for none) — matching Leaf's attribute types.
- Rendering Leaf as `<.live_component module={Leaf}>` rather than
  `<.leaf_editor>` is what keeps `style_nonce` (Leaf 0.13.5+) from warning on
  older Leaf under `--warnings-as-errors`: the live-component form ignores
  the unknown assign silently. Compile is clean with warnings-as-errors on the
  locked Leaf 0.13.8 and would be on an older one.
- On the locked core 3.10.0 / Leaf 0.13.8 the four `EditorCSPTest` tests all
  RUN (none skipped): the dead render carries both nonces, core's live-session
  `on_mount` restores them for the connected render, and with no nonce the
  editor renders `nonce=""` as before (an empty nonce matches nothing, and an
  old core means no core nonce policy — no regression).
- The lint test's `@component_tag` regex handles `>` inside quoted/`{…}` values
  and inner blocks, and asserts the number of inspected tags equals the number
  of Leaf mentions per file, so a render the pattern cannot parse fails loudly
  instead of being silently skipped. The hook-namespace and
  `PhoenixKitWeb.CSP`-only-in-the-helper guards also pass.
- The merge kept main's complete lock (Leaf 0.13.8, db_connection 2.10.3);
  README now states the real core range and the core/Leaf requirements for
  nonce-only style support.

One deliberate limitation, on record: with an older core the render emits
`nonce=""` on Leaf's inline tags — identical to the pre-PR behaviour of no
nonce attribute under a host policy, so nothing regresses there; only core
3.10+ can actually supply nonces.

## Gate

`mix precommit` green (compile --warnings-as-errors, deps.unlock
--check-unused, hex.audit, format --check-formatted, credo --strict, dialyzer
0 errors); 163 tests / 0 failures with PostgreSQL.
