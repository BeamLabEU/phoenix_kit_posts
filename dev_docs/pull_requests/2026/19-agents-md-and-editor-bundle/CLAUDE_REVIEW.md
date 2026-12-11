# PR #19 · Standardize AGENTS.md (and the editor's JS bundle, and gettext binding)

Reviewed 2026-12-11, after the merge (`32e2108`), against the code as it stands.
The title covers the documentation; the PR also moved the editor's inline script
into `priv/static/assets/phoenix_kit_posts.js` and rebound gettext in five views.
The gettext fix and its source-level guards are sound.

- **BUG - MEDIUM (open).** In Markdown mode, inserting an image writes it into
  the HIDDEN visual surface. `insertMedia/3` takes the visual element whenever it
  exists, but Leaf renders `#<id>-visual` in every mode and hides its wrapper, so
  the Markdown branch below it never runs.
  - Hybrid, the DEFAULT mode, is doubtful too: the hook inserts a raw `<img>`
    node, while Leaf's own inserter first switches the caret's line to source
    because otherwise "the picture was there for a few milliseconds and then
    gone" (comment in Leaf's `_insertImageByUrl`).
  - Leaf's changelog records the same two faults in its own `insert_image`, since
    fixed: it follows the mode. So the likely fix is
    `send_update(Leaf, id: "post-content-editor", action: :insert_image, url:, alt:)`
    per item, which would retire the hook.
  - **Not fixed here**: found by reading Leaf 0.13's code. It changes what happens
    in the browser, and this environment has none to check it in.
- **BUG - MEDIUM (open).** A video is inserted as an `<img>` / `![Video](…)`, in
  every mode, which shows a broken picture. Older than this PR (the bundle kept
  the inline script's behaviour). `insert_image` would not fix it.
