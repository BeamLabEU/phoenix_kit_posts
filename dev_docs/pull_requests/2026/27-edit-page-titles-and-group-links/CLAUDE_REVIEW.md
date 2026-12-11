# PR #27 · Name edit pages by their record, and fix the group links and group creation

Reviewed 2026-12-11 while OPEN, at `881c998`. **Verdict: good to merge.** Its one
broken promise depended on code outside the PR, now fixed on main.

Checked by merging it with main plus the fixes below: no conflicts, full suite
passes against PostgreSQL (the PR's own run had no database, so its new
integration tests had not run), and creating a group from form params works.

## Findings

- **BUG - HIGH (fixed on main).** "View Posts" did not filter. The PR links it to
  `/admin/posts?group=<uuid>`, but `Web.Posts` only stored that parameter to mark
  the Group dropdown: `load_posts/1` never used it and `list_posts/1` had no such
  option. The page would say one group and list every post. The dropdown has been
  just as dead on main. Now:
  - `list_posts/1` and `count_posts/1` take `:group_uuid`.
  - Only a group the viewer may see filters. Any other value shows all posts, so
    the URL cannot be used to learn what is in someone's private group.
  - The pager's links keep the filters; they dropped all of them.
- **BUG - MEDIUM (fixed on main).** The pager counted posts the list hides: the
  count ran before the visibility rule was added, so a user without
  `posts.view_all` was told how many drafts others have, and offered empty pages.
- **BUG - MEDIUM (fixed on main).** A refused group save turned a private group
  public. The form is redrawn from params that no longer held `visibility`, so
  the select fell back to its first option, "Public", and the next save stored
  that. This PR makes it easy to reach, since creating a group now works.
- **BUG - MEDIUM (fixed on main).** A crafted save could change the owner. Both
  changesets cast `user_uuid`, so an author could put their post in another
  user's name, or hand them a group. Both forms now drop the key.
- **BUG - MEDIUM (open, do after merging).** `create_post/2` has the mirror image
  of the bug this PR fixes: it adds a string key, so atom-keyed attributes, as in
  its own documented example, raise `Ecto.CastError`. Best fixed by sharing this
  PR's key choice between the two functions.
- **IMPROVEMENT - MEDIUM (open).** Until core releases `page_heading`
  (BeamLabEU/phoenix_kit#1105, still open; absent from the locked 3.11.0), the
  post edit page loses its header link to the post: the crumb is gone and nothing
  replaces it yet. The PR states the title fallback, but not this.
- **NITPICK (open).** "Failed to create group" does not say why; a slug already in
  use is the usual reason. Older than the PR.

Tests: `test/integration/post_list_filters_test.exs` and
`test/integration/form_ownership_test.exs`.
