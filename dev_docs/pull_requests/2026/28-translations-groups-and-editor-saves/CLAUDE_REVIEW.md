# PR #28 · Translate the posts and groups pages; manage_all holders manage groups; fix counters, tags and what the editor saves

Reviewed 2026-12-28 while OPEN, at `af05026`, merged with main at `49c368d`
(core 3.14.1, Leaf 0.17.2): no conflicts. The PR's own runs were against core 3.13.0.
**Verdict: good to merge with the fixes below**, which are in `761eccd` on top of it
("fixed" means there; that commit reaches main when the PR is merged with it).

## Findings

- **BUG - MEDIUM (fixed).** A refused save took a scheduled post off its schedule.
  The editor called `unschedule_post/1` and only then saved the fields. If that
  save was refused (a blank title), the post was already a draft and its publish
  job cancelled, while the flash said only "Failed to update post". The path to
  draft or unlisted was like this before; the PR adds the path to public. Both
  now run in one transaction with the save.
- **BUG - MEDIUM (fixed).** A refused save moved the publish time. The form was
  redrawn from params already converted to UTC, and the next save read that as
  the editor's local time: in Tallinn, 10:00 came back as 07:00 or 08:00. It
  predates the PR. The form now shows the time as typed.
- **BUG - MEDIUM (fixed).** `posts_max_tags` detached tags the author had not
  touched. A save now makes chips plus hashtags the whole tag set, cut to the
  limit, but the limit was never enforced before. A post already over it lost
  the excess on any save, a retitle included, without a word. The limit now
  only stops new tags.
- **IMPROVEMENT - MEDIUM (fixed).** The new hashtag rule (start of text or after
  whitespace) dropped `**#tag**` and `(#tag)`, which worked before, and cut words
  in scripts with combining marks (`#हिन्दी` became `ह`). Both are read now;
  `[text](#anchor)`, URL fragments and `[[Page#Heading]]` still are not tags.
- **IMPROVEMENT - MEDIUM (fixed).** The tag box: "#elixir" typed after the box's own
  "#" made a tag named "#elixir"; the box lost focus after every Enter, because
  each one replaces the input; and a name over the schema's 100 characters showed
  as a chip but was dropped at save. The "#" is stripped, focus returns, and the
  input stops at 100. Focus was not checked in a browser.
- **NITPICK (fixed).** A deprecated sigil escape in `phoenix_kit_posts_test.exs`
  warned on every test run.

## Not changed

- **NITPICK.** A refused setting is named by its key (`posts_max_tags`), not the
  translated label on the form. A key-to-label map is needed to fix it.
- **NITPICK.** Two people editing one post: the later save detaches tags the
  earlier one added, since the chips are the set as loaded. The title and content
  behave the same way.
- **Behaviour changes to know when releasing.** The content limit is enforced, so
  a post already over it cannot be saved from the editor until shortened or the
  limit raised. An editor save detaches tags that are neither a chip nor a
  hashtag. `like_post/2` and `dislike_post/2` return `{:error, :already_liked}` /
  `{:error, :already_disliked}` on a repeat. `posts.manage_all` now covers other
  users' groups.

## Checked and right

- Group edit and delete re-check `Access.can_manage_group?/2` in the event, and
  the group save passes on only the form's fields.
- The Tag filter and the group post counts use `Access.list_opts/1`, so neither
  reveals another user's draft.
- `delete_post/2` lowers the counters before the cascade, in one transaction.
- Likes lock the post row, so a double click cannot add two rows.
- The orphan check's `LIKE` pattern matches core's signed file URLs.

## Gate

On the merge with main plus the fixes: `mix precommit` passes; `mix test` with
PostgreSQL gives 299 tests, 0 failures. The seven tests that cover the fixes fail
against the PR's own code.
