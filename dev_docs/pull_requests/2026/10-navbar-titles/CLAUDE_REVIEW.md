# PR #10 · Move admin page titles into the navbar

Reviewed 2026-12-11, after the merge (`fc64da1`). No findings in the change;
PR #21's header trail has since replaced most of it.

Seen on the groups page while reading, older than this PR and **not fixed**:

- **BUG - MEDIUM.** The "Search Groups" box does nothing. `Web.Groups` passes
  `:search` to `list_user_groups/2`, which ignores every option but `:preload`.
