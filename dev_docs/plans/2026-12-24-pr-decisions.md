# Decisions on the open questions of PR #28 (2026-12-24)

Put to the external panel (kimi K3.1 Pro on the brief, codex on the diff) and decided
on the arguments.

## 1. `posts.manage_all` without `posts.view_all` opens a private group by its URL

**Decided: keep.** Managing implies seeing, for posts and groups alike:
`Access.can_view_post?/2` already counts `manage_all`, and Max's rule is that whoever
may manage everyone's posts manages their groups too. Requiring `view_all` would
redirect a manager away from a group they may rename or delete. Nothing else leaks:
authors' emails stay behind `can_see_author_email?/2` (`view_all`), and the listings
still widen only with `view_all`. Only the `Access` moduledoc changed.

## 2. English month names

**Decided: use what core 3.13.0 (the floor) already has; no core change.**
`PhoenixKitPosts.Web.Dates` writes dates with `PhoenixKit.Utils.Date.short_month/1`,
`to_site_date/1` and core's `"%{month} %{day}, %{year}"` catalogue entry (et:
`"%{day}. %{month} %{year}"`), and datetimes with `format_short_datetime/1`, all in the
released core. Visible changes besides the language: abbreviated month names, 24-hour
times on the details page, and dates in the site time zone instead of UTC. The call to
core's backend is a qualified `Gettext.gettext/3` (a function, not a macro), so posts'
extraction does not pick the msgid up and the module's catalogue stays its own; the
source guard in `phoenix_kit_posts_test.exs` now skips such qualified calls.
