# PR #31: Fix guide findings: editor groups, private-group wording, Unlisted card, capped Tag menu

- **Author:** mdon
- **Reviewed at:** `0fdb436`, 2026-12-30, while open; based on current `main` (`954700f`)
- **Verdict:** good to merge with the fixes below. They are in the commit that adds this file.

## Findings

### IMPROVEMENT - MEDIUM: the Groups card did not say whose group is whose (fixed)

With `posts.manage_all` the card now lists other people's groups. Group names are unique per owner only, so two people's
"News" were two identical checkboxes, and ticking the wrong one puts the post in someone else's group. The hint under
them still said "your personal collections". Other people's groups now read "by <owner>", as on the Groups page (the
email only where `Access.can_see_author_email?/2` allows it), and the hint no longer says "personal".

The label rule existed three times (posts list, post page, groups page); all of them and the card now use
`Web.UserLabel.owner/2`.

### IMPROVEMENT - MEDIUM: the editor's own groups lost their order (fixed)

The card was ordered by `position`, which `reorder_groups/2` sets; `list_groups/1` orders by name. The editor's own
groups now come first, by `position`, then the others by name.

### NITPICK: the Tag note showed when nothing was cut (fixed)

With exactly 200 tags the menu is complete, but the note said only the 200 most used are listed. One tag past the cap is
now read to tell the two apart, as the Groups page does.

### NITPICK: a long group list made the card as tall as the list (fixed)

The checkbox list now scrolls past a fixed height. Not checked in a browser.

## Not changed

- **NITPICK.** The posts list's Group filter and "Add to Group" menu name groups without their owner, so the same
  ambiguity is there. It predates the PR.
- **NITPICK.** `list_groups/1` is read without a limit in the editor, as in the posts list. The Groups page caps at 200;
  a cap here would need a search in the card.
- Reaching a tag outside the 200 still needs `?tag=<uuid>`, as the PR says.

## Checked and right

- **No wider access.** The card offers only what `Access.can_add_to_group?/2` allows, and `sync_groups/3` re-checks each
  group at save. A post's group that the editor was not shown is still left alone.
- **`posts.manage_all` without `posts.view_all`** sees public groups and its own, as in "Add to Group".
- **The five cards add up to the total:** `Post` has exactly those four statuses, and each count uses the same visibility
  options as the total.
- **The new "Private" wording** matches `Access.group_list_opts/1`. It leaves out that a `manage_all` holder can open a
  private group by its edit URL.
- The new strings are translated in et and ru.

## Tests

Added: the card's order, the owner label and the email rule in the rendered editor; no note at exactly 200 tags.
Full suite with a database: 333 tests, 0 failures (332 on the PR as submitted). `mix precommit` passes.
