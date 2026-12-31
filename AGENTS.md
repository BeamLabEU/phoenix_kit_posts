# AGENTS.md

Guidance for AI agents working on `phoenix_kit_posts`.

## Overview

Social, feed-style posts for PhoenixKit: user-generated posts (`post` /
`snippet` / `repost`), tags with hashtag parsing, Pinterest-style groups
(boards), likes and dislikes, media attachments with ordering and a featured
image, @mentions, a view counter, and scheduled publishing. Comments on a post
come from `phoenix_kit_comments`; the post details page embeds its
`CommentsComponent` and this module answers the comments resource-handler
callbacks. `PhoenixKitPosts` is both the `PhoenixKit.Module` implementation
and the context module for every post operation. This is a library, not a
standalone Phoenix app.

- **Depends on:** `phoenix_kit` `>= 3.15.0 and < 4.0.0` (the first
  core with `Migrations.ModuleChain`, the plain `stat_card` and
  `Mentions.viewer_scope/1`; the reasons are on the pin in `mix.exs`),
  `phoenix_kit_comments` `~> 0.5` (hard; `Web.Details` does an unguarded
  `use PhoenixKitComments.Embed`), `leaf` `~> 0.15` (the post editor),
  `phoenix_live_view` `~> 1.1`, `mdex` `~> 0.13` (Markdown rendering on the
  details page, wiki links included).
- **Consumed by:** no sibling module depends on the package. Core reaches it
  optionally (`Code.ensure_loaded?/1`): `PhoenixKit.ResourceLinks` registers
  `PhoenixKitPosts` as the `"post"` comment resource handler, the Sitemap
  module lists public posts, and `ProcessScheduledJobsWorker` calls
  `process_scheduled_posts/0` as its catch-up. `phoenix_kit_comments` calls
  `on_comment_created/3`, `on_comment_deleted/3` and
  `resolve_comment_resources/1` through that registry. Core's
  `PhoenixKit.Mentions` calls `visible_resource_uuids/2` (which posts a
  person may open: the posts key, then `Access.can_view_post?/2`, scope read
  fresh) before it tells someone they were mentioned in a comment on a post,
  and before it quotes the comment; without it core cannot tell and pings
  people who cannot open the post.
- **Admin surface:** tab `:admin_posts` "Posts" at `/admin/posts` (group
  `:admin_modules`, `match: :prefix`), subtabs `:admin_posts_all` "All Posts"
  (`/admin/posts`, `match: :exact`) and `:admin_posts_groups` "Groups"
  (`/admin/posts/groups`); hidden CRUD tabs `/admin/posts/new`,
  `/admin/posts/:id`, `/admin/posts/:id/edit`, `/admin/posts/groups/new`,
  `/admin/posts/groups/:id/edit`; settings tab `:admin_settings_posts` at
  `/admin/settings/posts`. Every tab carries `permission: "posts"` except
  the settings tab, which carries `"posts.settings"`.
- **Module key** `"posts"`; settings prefix `posts_`.

## What this module does NOT do

- Long-form articles, `.phk` content, versioned or multilingual pages: that is
  core's Publishing module. Posts is the social counterpart, not a CMS.
- Comment storage, threading or moderation: `phoenix_kit_comments` owns it.
  The `PostComment`, `CommentLike` and `CommentDislike` schemas map the older
  `phoenix_kit_post_comments` / `phoenix_kit_comment_likes` /
  `phoenix_kit_comment_dislikes` tables and are not used by the context
  (`Post.has_many :comments` still points at `PostComment`). Do not build new
  comment features on them.
- Per-view rows: view tracking is the denormalized `view_count`, bumped once
  per connected visit to the details page. The `PostView` schema
  (`phoenix_kit_post_views`) is not written by anything.
- Writing NEW migrations for the 13 tables' CURRENT shape: they still ship in
  core's chain (V135/V167/V168/V185) on every install. This module's own
  chain (see Database & migrations) owns their FUTURE shape and today only
  adopts what core already created — it is not where a from-scratch table
  would be added.
- Its own editor or media picker: the editor is core's Leaf component and the
  picker is core's `MediaSelectorModal`. The module's one JS bundle
  (`js_sources/0`) carries two hooks, the editor's media inserter and its
  wiki-link opener.
- Its own PubSub topics: nothing here broadcasts.
- A comments handler registration in host config: core's `ResourceLinks`
  registers `"post"` automatically when the module is loaded.

## Commands

```bash
mix deps.get
createdb phoenix_kit_posts_test          # once; DB-backed tests are tagged :integration and auto-skip without it
mix test
mix precommit                # compile --warnings-as-errors + format + credo --strict + dialyzer; run before every commit
```

`phoenix_kit*` deps resolve from Hex. To run against a local checkout, export
`<APP>_PATH` (the dep's app name upper-cased plus `_PATH`); `pk_dep/3` in
`mix.exs` swaps the Hex pin for a `path:` dep at resolve time. Unset means the
Hex pin, so `mix hex.publish` is unaffected. Run `mix deps.get` with the var
exported before the first `mix test` (a stale lock aborts on the optional
`igniter` dep), and never commit a hand-edited `path:` tuple.

```bash
PHOENIX_KIT_PATH=../phoenix_kit mix deps.get && PHOENIX_KIT_PATH=../phoenix_kit mix test
```

Only `:phoenix_kit` goes through `pk_dep/3`. `:phoenix_kit_comments` is a
plain Hex pin, so a local comments checkout means a temporary
`{:phoenix_kit_comments, path: "../phoenix_kit_comments", override: true}`
reverted together with `mix.lock` before committing.
`test/core_pin_conformance_test.exs` fails on a committed `path:` dep and on a
three-segment core pin (`~> 3.15.0` would exclude the next core minor for every
host); move its `@must_admit` / `@must_reject` lists together with the pin.

Repo-local aliases:

- `mix quality` — `format` + `credo --strict` + `dialyzer` (applies formatting).
- `mix quality.ci` — `format --check-formatted` + `credo --strict` + `dialyzer`: it CHECKS formatting rather than applying it, so run `mix format` first.

## Conventions

- Module key `"posts"` in every callback. Tab ids are prefixed `:admin_posts`
  (main tabs) and `:admin_settings_posts` (settings). URL segments use
  hyphens, never underscores (the behaviour test checks tab paths).
- Navigation and redirects go through `PhoenixKit.Utils.Routes.path/1`; never
  a relative or hand-built path. The one raw path is the `path` that
  `resolve_comment_resources/1` returns (`/admin/posts/<uuid>`): the comments
  contract wants it WITHOUT the prefix, because the renderer applies
  `Routes.path/1` once.
- Routing: every admin page is a `live_view:` tuple on a tab in
  `admin_tabs/0` / `settings_tabs/0`; core compiles them into
  `live_session :phoenix_kit_admin`. No `route_module/0`. Never hand-register
  these routes in a host router (a different live_session loses the admin
  layout and breaks cross-session navigation); see core's
  `guides/custom-admin-pages.md`.
- LiveViews `use PhoenixKitWeb, :live_view` (all six). Templates are
  `.html.heex` colocated files; none wraps in `LayoutWrapper` (admin LVs never
  do). Core provides `@phoenix_kit_current_scope`, `@phoenix_kit_current_user`,
  `@current_locale` and `@url_path`.
- Gettext: own backend `PhoenixKitPosts.Gettext` (`priv/gettext`, locales en,
  et, ru; `priv` is in the Hex package files so the catalogs ship, and the
  behaviour test asserts a `ru` lookup resolves). **All six LiveViews carry
  `use Gettext, backend: PhoenixKitPosts.Gettext` directly under their
  `use PhoenixKitWeb, :live_view`, and a new one must too.** The backend is
  resolved per call site at expansion time, so the ORDER is the whole rule: a
  `gettext/1` written above that line still binds to core's backend, its msgid
  lands in no catalogue of this package, and it renders raw English in every
  locale with no compile error and no runtime signal. A colocated
  `.html.heex` compiles into its module, so the template inherits whichever
  binding the module ends with. Extract and merge from the repo root
  (`mix gettext.extract && mix gettext.merge priv/gettext`); `en` is
  intentionally all-empty (fallback to the msgid). No catalog-data strings
  need `*_noop` anchors today.
- Admin UI uses core's components where one exists: `stat_card
  variant="plain"` (list counters), `status_badge` with this module's
  translated `label` and `color` (`wrap={false}` in table cells),
  `empty_state`, `pagination_controls` with `ends`. The posts list shows its
  last page for a page past the end (`Web.Posts.load_posts/1`).
- Dates on the pages go through `PhoenixKitPosts.Web.Dates` (core's
  translated month names and `"%{month} %{day}, %{year}"` entry, site time
  zone), never `Calendar.strftime/2`, whose month names are always English.
- JS hooks: one bundle, `priv/static/assets/phoenix_kit_posts.js`, assigning
  `window.PhoenixKitPostsHooks` and declared by `js_sources/0` (`@impl` is
  fine — the core floor declares the callback). It holds
  `PhoenixKitPostsMediaInserter`, the post editor's media inserter, and
  `PhoenixKitPostsLinkOpener`, which opens a Ctrl/Cmd-clicked wiki link in
  a new tab (same-origin paths only). Hook names
  stay namespaced because the fold into `window.PhoenixKitHooks` is
  last-write-wins across every module's bundle and core's own hooks. Never
  register a hook or a page helper from an inline `<script>` in a template:
  morphdom does not execute a script tag it inserts, so it works on a hard
  page load and is silently dead after any LiveView navigation.
- `enabled?/0` reads `posts_enabled` and rescues everything to `false` (the
  DB may not be up). The other rescue sites are deliberate and short:
  `count_posts/1` (to `0`), `resolve_comment_resources/1` (to `%{}`)
  and `Post.unique_slug/2` (to the unsuffixed slug); activity logging
  needs none, since core's `log/3` never raises. Everything else raises; do not add blanket rescues.
  `PhoenixKit.RepoHelper.repo/0` is the only repo access.
- Activity logging: `log_post_activity/4` writes `PhoenixKit.Activity.log/3`
  entries with `module: "posts"`, `mode: "auto"`, `resource_type: "post"`,
  `resource_uuid`, and metadata `%{"actor_role" => "user", "title" => title}`.
  Actions are `post.created`, `post.published`, `post.deleted`, `post.liked` (updates are
  not logged), plus `group.updated` and `group.deleted` (`update_group/3`,
  `delete_group/2`; `resource_type: "post_group"`, metadata `name`; actor
  rule as for a post's delete, the group's owner being the fallback). The actor is the creator for `created`; for `published` and
  `deleted` it is the `:actor_uuid` option when the caller passes one (the
  admin LiveViews pass `PhoenixKitWeb.Actor.opts/1`), else the post's author;
  that helper's `:acting_user_uuid` / `:impersonated_by_uuid` are passed on to
  core's log, so an action in a borrowed session names the real person.
  Core's log never raises, so logging can never fail the post operation. Metadata carries the title and nothing else
  about the user.
- Soft delete: none. `delete_post/2` is a hard delete; the FK cascades remove
  media, likes, assignments and mentions. In the same transaction it cancels
  the post's pending `ScheduledJobs` rows and lowers `usage_count` /
  `post_count` of the tags and groups the post was in (the cascade does not).
  `ScheduledPostHandler` answers `:ok` for a post that is gone.
- Counters move only with a row. `add_tags_to_post/2` raises `usage_count`
  only when `insert_all(..., on_conflict: :nothing)` inserted the assignment
  (the join schema has no key of its own to come back nil). Likes and
  dislikes have no `(post_uuid, user_uuid)` index yet (Phase 1), so
  `like_post/2` / `dislike_post/2` lock the post row, refuse a reaction that
  is already there (`{:error, :already_liked}` / `:already_disliked`), and
  removal deletes every row of the pair and lowers the counter by the number
  deleted. Never `get_by` on the pair: it raises on a duplicate.
- Hashtags (`parse_hashtags/1`) start the text or follow whitespace, `,`, `(`,
  `*` or `~`, and hold letters of any script (combining marks included), digits
  and underscores (`\_` too: Leaf escapes an underscore beside a non-ASCII
  letter), so a URL fragment, `[text](#anchor)` and a
  `[[Page#Heading]]` wiki link are not tags.
- Publishing from any page goes through `publish_post/2`: the list's buttons,
  the details page's status buttons and the editor's Status select (which
  saves the other fields first; a new post is created as a draft and then
  published or scheduled). A scheduled post is unscheduled first, in the editor in
  one transaction with the save, so a refused save keeps its schedule. A new post
  that cannot be scheduled stays a draft and the editor says so in a warning
  flash on the post's edit page.
- The editor's Groups card is reconciled at save (`Web.Edit.sync_groups/3`):
  only the groups the form offered are added or removed, each re-checked
  with `Access.can_add_to_group?/2`; no `group_ids` in the params means no
  card, so nothing changes. The card offers what the list's "Add to Group"
  does (`Web.Edit.editor_groups/1`): the editor's own groups, and with
  `posts.manage_all` every group it can see, those marked with their owner.
- With `posts_seo_auto_slug` on, `Web.Edit` drops `slug` from the params and
  `Post.changeset/2` decides (unique from the title for a new post, unchanged
  for an existing one). The LiveViews never slugify. A title or group name
  with nothing to slug is a changeset error on `slug`.
- A refused save names its reason in the flash (`Web.FormErrors.with_reason/2`:
  the changeset's first error, field label and message translated).
- `Web.Settings` refuses a numeric setting that is not a whole number in the
  range its input advertises (`@integer_ranges`) and then writes nothing;
  the list and the editor read numeric settings with
  `Settings.get_integer_setting/2`, never `String.to_integer/1`.
- Statuses are strings: `draft` (default), `public`, `unlisted`, `scheduled`.
  Types: `post`, `snippet`, `repost` (a repost carries `repost_url`).
- Publishing is a single-statement compare-and-swap. `publish_post/2` updates
  `WHERE status IN only_if` (default `draft`/`scheduled`/`unlisted`) with
  `update_all`, so exactly one caller wins and logs, however many hold the
  same stale struct. A loser gets `{:ok, reloaded}` (never an error, because
  the scheduled handler turns errors into failed jobs). Never move that guard
  back onto the in-memory `post.status`. Publishing bypasses
  `Post.changeset/2` on purpose (sets `updated_at` by hand) so it cannot
  regenerate the slug.
- Two sweeps exist by design: this module's Oban worker
  `Workers.PublishScheduledPostsJob` (`queue: :posts`, `max_attempts: 3`) and
  core's `ProcessScheduledJobsWorker` catch-up, both calling
  `process_scheduled_posts/0`. The sweep and `ScheduledPostHandler` pass
  `only_if: ["scheduled"]`, so a post moved back to draft after scheduling is
  never published by a retry or a sweep. `process_scheduled_posts/0` counts
  only winners.
- Scheduling: `schedule_post/4` sets `status: "scheduled"` + `scheduled_at`,
  cancels pending `ScheduledJobs` rows for the post, and creates a new job for
  `ScheduledPostHandler` (`job_type "publish_post"`, `resource_type "post"`)
  in one transaction; `unschedule_post/1` cancels the jobs and reverts to
  draft. `Post.changeset/2` refuses a past `scheduled_at` only when the
  schedule or the status is what is changing, so editing other fields of a
  scheduled post keeps its schedule.
- `scheduled_at` is stored as a UTC instant and edited as a `datetime-local`
  wall clock in the EDITOR's zone (`Web.ScheduleInput`: the user's
  `user_timezone`, else the site `time_zone` setting, else UTC, via core's
  `get_user_timezone/1`); named zones follow daylight saving on the date
  typed, legacy fixed offsets still work. The zone the schedule was typed in
  is kept in `Post.time_zone` (validated by `Utils.TimeZone.valid?/1`, max 64
  chars; nil on rows older than the column).
- Slugs: `Post.changeset/2` treats an ABSENT `slug` change as "unchanged",
  an explicit non-blank slug as authoritative, and an explicitly blank slug as
  "regenerate from the title" (the column is NOT NULL). Generation uses
  core's `Slug.slugify/2` (romanizing) and core's `Slug.ensure_unique/2`
  (suffix `-2`, `-3`, ... until free, excluding the post's own row). The
  uniqueness probe is advisory; the DB unique index on `slug` is the
  authority, and `get_post_by_slug/2` uses `repo().one()`, which raises on
  duplicates. `PostTag` and `PostGroup` slug the same way (tag slug unique;
  group slug unique per `user_uuid`).
- Column widths are the validation authority. Every `character varying(n)`
  column a caller can write is bounded by its schema's `column_widths/0` — the
  same map `PhoenixKitPosts.Migrations` builds its DDL from — and never by an
  independent number. A changeset that allows more than the column does not
  produce a form error, it produces a raw `22001` at insert time: the subtitle
  was checked against 500 against a `varchar(255)` column, `repost_url` was not
  checked at all, and a colliding 255-character title generated a 257-character
  slug. `slugify/1` and `unique_slug/2` therefore pass `max_length:` to core's
  `Slug`, which trims the base to make room for the `-2` suffix, and `Web.Edit`
  clamps the `posts_max_title_length` / `posts_max_subtitle_length` counters to
  the real widths so a setting above the column is absorbed, not advertised.
- Post content is Markdown, rendered on the details page by MDEx with GFM
  extensions and `render: [unsafe: true]`, then passed through core's
  `HtmlSanitizer.sanitize/1`. Never render post HTML without the sanitizer.
- Wiki links: `[[Target]]` / `[[Target|Alias]]` / `[[Target#Heading]]` in
  content. `PhoenixKitPosts.resolve_wiki_targets/2` is the one resolver (one
  query; slug first, then title case-insensitively, oldest post wins a
  shared title; `#heading` ignored; capped at 200 targets) and always gets
  `Access.list_opts/1`, so a link never reveals a post its viewer may not
  see. `Web.Edit` answers Leaf's `{:leaf_resolve_links, …}` with it; the
  editor uses `follow: :modifier` (a bare click edits the link), and
  `{:leaf_link_clicked, …}` re-resolves the target server-side (the
  payload's `href` is client-supplied) and pushes
  `phoenix-kit-posts:open-url` so the post opens in a NEW tab — navigating
  the editor's own tab would discard unsaved work. A missing target opens
  `/admin/posts/new?title=…`, which prefills the title. `Web.Details`
  rewrites MDEx `WikiLink` nodes in the AST (`wikilinks_title_after_pipe`):
  a resolved one links to the post, any other becomes its plain text.
- Editor mode: the setting value goes straight to Leaf's `:mode`, whose
  normalizer has no catch-all, so `Web.Edit.__normalize_editor_mode__/1` maps
  anything outside `[:visual, :hybrid, :markdown, :html]` to `:hybrid`.
  `PhoenixKit.Settings.get_editor_mode/0` is called directly (the core
  floor has it); a raise (no repo) falls back to `:hybrid`.
- Media: `PostMedia` rows are unique on `(post_uuid, position)`; the
  featured image IS the row at `position: 1` (`set_featured_image/2` deletes
  and reinserts it in a transaction), so a reorder that moves another file
  to position 1 changes the featured image. Content
  image/video insertion into the body is `push_event("insert-media", %{items:
  [%{url, type}]})` from `Web.Edit`. LiveView redispatches a pushed event on
  `window` as `phx:insert-media`, and the `PhoenixKitPostsMediaInserter` hook
  — bound to the hidden `#post-content-media-inserter` div in
  `web/edit.html.heex`, whose `data-editor-id` names the Leaf editor — writes
  each item into the editor's visual surface, or its markdown textarea as the
  fallback. File URLs come from core's `Storage.URLSigner`.
- Authorization in the LiveViews goes through `PhoenixKitPosts.Access`, one
  rule for every page: acting on a post (edit, delete, publish, unpublish,
  change status, add to a group, single or bulk) needs authorship or
  `posts.manage_all`; seeing another user's unpublished post (anything but
  `public`/`unlisted`) needs `posts.view_all` (or `manage_all`); an author's
  email shows only to the author or a `posts.view_all` holder; the admin
  list filters with `Access.list_opts/1` (`list_posts/1`'s `:visible_to`).
  Groups (boards) follow the same split: the posts list's Group dropdown
  and `?group=` filter see the viewer's own boards and public ones (`Access.group_list_opts/1`,
  `list_groups/1`'s `:visible_to`; `Web.Posts.drop_unknown_group_filter/1`
  drops any other `?group=` value back to all posts, so the filter never
  reveals what a hidden board holds). The Groups page (`Web.Groups`) opens
  on that same set (`?show=all`, the default) and lists only the viewer's
  own boards with `?show=mine` (`list_user_groups/2`); a board's post count
  covers only the posts the viewer may see (`count_posts_by_group/2` with
  `Access.list_opts/1`). Editing or deleting a board needs its ownership or
  `posts.manage_all`, as for a post (`Access.can_manage_group?/2`: the
  page's buttons, `Web.Groups`' `delete_group` and `Web.GroupEdit`'s load
  and save); editing never changes the owner. The list's Tag filter
  (`?tag=`) works the same way: it offers only the tags on posts the viewer
  may see (`list_tags/1`), and `Web.Posts.drop_unknown_tag_filter/1` drops
  any other value. Posts go only into the viewer's own boards unless
  they hold `posts.manage_all` (`Access.can_add_to_group?/2`, checked in
  `bulk_add_to_group`).
  The form never sets the owner: `Web.Edit` drops `user_uuid` from the
  params, and `Web.GroupEdit` passes on only its own fields (the group
  changeset also casts `post_count`, `position` and `cover_image_uuid`).
  Every write `handle_event` re-checks — hidden buttons are not the guard —
  and checks use `Scope.can?/2`, never role names or raw key membership.
- `Web.Settings` needs `posts.settings` at mount and on `save` /
  `reset_defaults`, and `save` writes only the `posts_*` keys in its
  `@defaults` map, and only scalar values: the params are client-supplied,
  so writing every key in them would let the page set any site setting, and
  a crafted map value would crash the event.
- Comments seam: `Web.Details` renders
  `PhoenixKitComments.Web.CommentsComponent` with `resource_type="post"` and
  keeps `use PhoenixKitComments.Embed`, which forwards the composer's
  `{:leaf_changed, ...}` message into the component; without it "Post
  Comment" silently submits empty content. `on_comment_created/3` and
  `on_comment_deleted/3` maintain `comment_count`; the `{:comments_updated,
  _}` message refreshes the page.
- UUIDv7 primary keys everywhere (`uuid_generate_v7()`, never
  `gen_random_uuid()`); every table-backed schema has
  `use PhoenixKit.SchemaPrefix` right after `use Ecto.Schema`
  (`test/schema_prefix_conformance_test.exs` enforces it).
- `css_sources/0` returns `[:phoenix_kit_posts]` (an atom list, the OTP app
  name), so the host's Tailwind picks up this module's templates. Without it
  classes unique to these templates are purged.
- Dialyzer runs with `list_unused_filters: true`; `.dialyzer_ignore.exs`
  holds one entry, the Gettext/Expo `call_without_opaque` false positive at
  `gettext.ex:1` that every backend with a plural entry gets (the same skip
  as the other `phoenix_kit_*` packages). Any other entry covering a
  not-yet-released core API is removed the moment the floor moves to the
  release that adds it.

### Landmines

- A new string renders raw English in `et`/`ru` while every catalogue count
  says "complete": its `gettext/1` call sits ABOVE the
  `use Gettext, backend: PhoenixKitPosts.Gettext` line in its module (or the
  module has none), so it bound to core's backend and its msgid is in no
  catalogue here. Nothing warns. The check is a code-vs-catalogue diff, not an
  empty-msgstr count: `grep` the msgids out of `lib/` and look for them in
  `priv/gettext/default.pot`. This bit every LiveView but `Web.Settings`
  before 2026-09-08.
- A hook or page helper that works on a hard reload and does nothing after a
  live navigation is registered from an inline `<script>` — morphdom does not
  execute inserted script tags, and the LiveSocket's hook map was fixed at
  construction (the console reads `unknown hook found for "…"`). This is what
  killed editor media insertion before 2026-09-08. Everything client-side goes
  in `priv/static/assets/phoenix_kit_posts.js`.
- The media inserter is dead in a host that does not run core's
  `:phoenix_kit_js_sources` compiler: the bundle only reaches the browser
  through the host's `compilers:` list plus the vendored
  `/assets/vendor/phoenix_kit_modules.js` script tag. The compiler re-folds on
  every host `mix compile`, so a deploy that recompiles the host is enough;
  a host that never registered the compiler gets a compile-time warning from
  `PhoenixKitWeb.Integration` and nothing else. Since this is the module's
  first bundle, check that warning on a host before blaming the hook.
- The module reports itself disabled, every count reads 0, or a suite passes
  while exercising nothing: `enabled?/0` and `count_posts/1` rescue DB errors
  into `false` / `0`. Two causes: `config :phoenix_kit, repo:` missing (the
  harness test is the loud failure), or a core below 2.16 (`42703
  undefined_column` on `time_zone` from every query that names `Post`).
- A post published twice, logged twice, or a scheduled post that the author
  drafted going live anyway: someone reintroduced an in-memory status check
  or dropped `only_if: ["scheduled"]` from the sweep/handler path. The
  compare-and-swap in `transition_to_public/2` is the guard; the
  `Integration.PublishPostTest` asserts one activity row.
- A save that 500s with `Postgrex.Error ... 22001 string_data_right_truncation`
  and no form error means a `validate_length/3` disagrees with its column: the
  widths in `column_widths/0` are the authority and every writable varchar must
  be bounded by one. `test/integration/column_width_test.exs` is the check; a
  suite run without a database cannot see any of it.
- `Ecto.MultipleResultsError` from `get_post_by_slug/2` means duplicate slugs
  got in; `unique_slug/2` rescues a missing repo into the unsuffixed slug, so
  a suite without a DB cannot see collisions. `Integration.SlugUniquenessTest`
  is the check.

## Architecture

```
lib/
  phoenix_kit_posts.ex                    # PhoenixKit.Module callbacks + the whole context
  phoenix_kit_posts/
    access.ex                             # PhoenixKitPosts.Access: who may see / act on a post, settings key
    permission_backfill.ex                # one-time sub-key grant to roles holding "posts"
    gettext.ex                            # PhoenixKitPosts.Gettext backend (priv/gettext)
    migrations.ex                         # PhoenixKitPosts.Migrations: module-owned chain, V1 adopts core's 13 tables
    schemas/
      post.ex                             # Post: statuses, types, slug + time_zone rules
      post_like.ex, post_dislike.ex       # one row per (post_uuid, user_uuid)
      post_tag.ex, post_tag_assignment.ex # tags (auto-slug) + join
      post_group.ex, post_group_assignment.ex  # boards (slug unique per user) + join
      post_media.ex                       # (post_uuid, position) unique; position 1 = featured
      post_mention.ex                     # (post_uuid, user_uuid) unique; mention_type
      post_view.ex                        # unused; view_count on Post is the counter
      post_comment.ex, comment_like.ex, comment_dislike.ex  # legacy; comments live in phoenix_kit_comments
    handlers/scheduled_post_handler.ex    # PhoenixKit.ScheduledJobs.Handler: publish_post(only_if: ["scheduled"])
    workers/publish_scheduled_posts_job.ex # Oban cron worker, queue :posts, calls process_scheduled_posts/0
    web/
      posts.ex (+ .html.heex)             # list, filters, search, pagination, bulk publish/delete
      edit.ex (+ .html.heex)              # create/edit: Leaf editor, tags, mentions, groups, schedule, slug, media
      details.ex (+ .html.heex)           # single post, Markdown render, likes, embedded comments
      groups.ex, group_edit.ex (+ .html.heex)
      settings.ex (+ .html.heex)          # the posts_* settings page
      csp.ex                              # Web.CSP: the page's CSP nonces, from core's PhoenixKitWeb.CSP
      user_label.ex                       # Web.UserLabel: whose post/group, email only where Access allows it
      schedule_input.ex                   # datetime-local <-> UTC in the editor's zone
priv/gettext/                             # default.pot + en/et/ru
priv/static/assets/phoenix_kit_posts.js   # js_sources/0 bundle: PhoenixKitPostsMediaInserter, PhoenixKitPostsLinkOpener
test/support/                             # Test.Repo, DataCase (fixtures + assert_activity_count/3)
```

Key context areas in `PhoenixKitPosts`: CRUD (`create_post/2` requires an
existing user, `update_post/2`, `delete_post/2`, `get_post/2`, `get_post!/2`,
`get_post_by_slug/2`, `resolve_wiki_targets/2`, `list_posts/1` with `:user_uuid` / `:status` / `:type` /
`:group_uuid` / `:tag_uuid` / `:search` / `:page` + `:per_page` / `:preload`, `count_posts/1`,
`list_public_posts/1`); publishing (`publish_post/2`, `schedule_post/4`,
`unschedule_post/1`, `draft_post/1`, `process_scheduled_posts/0`); counter
caches (`increment_*`/`decrement_*` for like, dislike, comment; `view`);
likes/dislikes (`like_post/2` ... `list_post_dislikes/2`); comments handler
callbacks; tags (`find_or_create_tag/1`, `parse_hashtags/1`,
`add_tags_to_post/2`, `remove_tag_from_post/2`, `list_popular_tags/1`); groups
(`create_group/2` ... `reorder_groups/2`, `add_posts_to_group/3`); mentions;
media (`attach_media/3`, `detach_media/2`, `reorder_media/2`,
`set_featured_image/2`, `get_featured_image/1`, `remove_featured_image/1`).

### Tables (all in core's chain)

| Table | Schema | Notes |
|-------|--------|-------|
| `phoenix_kit_posts` | `Post` | slug unique; `user_uuid` NOT NULL FK; `time_zone` |
| `phoenix_kit_post_likes` | `PostLike` | unique `(post_uuid, user_uuid)` |
| `phoenix_kit_post_dislikes` | `PostDislike` | unique `(post_uuid, user_uuid)` |
| `phoenix_kit_post_tags` | `PostTag` | slug unique (`phoenix_kit_post_tags_slug_index`) |
| `phoenix_kit_post_tag_assignments` | `PostTagAssignment` | unique `(post_uuid, tag_uuid)` |
| `phoenix_kit_post_groups` | `PostGroup` | unique `(user_uuid, slug)` |
| `phoenix_kit_post_group_assignments` | `PostGroupAssignment` | unique `(post_uuid, group_uuid)` |
| `phoenix_kit_post_media` | `PostMedia` | unique `(post_uuid, position)` |
| `phoenix_kit_post_mentions` | `PostMention` | unique `(post_uuid, user_uuid)` |
| `phoenix_kit_post_views` | `PostView` | unused |
| `phoenix_kit_post_comments` | `PostComment` | legacy |
| `phoenix_kit_comment_likes` | `CommentLike` | legacy |
| `phoenix_kit_comment_dislikes` | `CommentDislike` | legacy |

Denormalized counters on `Post`: `like_count`, `dislike_count`,
`comment_count`, `view_count`, maintained by the context, never by the
LiveViews directly.

### Permissions

Base key `"posts"` (`permission_metadata/0`; icon `hero-document-text`)
reaches the module: write and manage your own posts, see published ones.
Sub-permissions, enforced in the module by `PhoenixKitPosts.Access`:

| Key | Allows |
|-----|--------|
| `posts.manage_all` | Edit, delete, publish and unpublish other users' posts; edit and delete their groups |
| `posts.view_all` | See other users' drafts/unpublished posts and every author's email |
| `posts.settings` | Open and save the settings page |

Admin gets them from core's boot auto-grant, Owner through `"*"`.
`migrate_legacy/0` grants each once to every role that already held
`"posts"` (`PhoenixKitPosts.PermissionBackfill`, one flag per key:
`posts_manage_all_backfilled`, `posts_view_all_backfilled`,
`posts_settings_backfilled`); a flag is set only when every grant
succeeded, so a failed pass retries on the next boot, and a role granted
`"posts"` later gets the narrow meaning. A new sub-key that narrows the base
key needs its own entry in `@sub_key_backfills`.

### Settings keys

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| `posts_enabled` | boolean | true | Module on/off |
| `posts_per_page` | integer | 20 | Posts per page in admin listing |
| `posts_default_status` | string | "draft" | Default status for new posts |
| `posts_likes_enabled` | boolean | true | Enable/disable like system |
| `posts_allow_scheduling` | boolean | true | Allow scheduled publishing |
| `posts_allow_groups` | boolean | true | Allow post groups/boards |
| `posts_seo_auto_slug` | boolean | true | Auto-generate URL slugs |
| `posts_show_view_count` | boolean | true | Show view counts publicly |
| `posts_max_media` | integer | 10 | Max media attachments per post |
| `posts_max_title_length` | integer | 255 | Max title character length |
| `posts_max_subtitle_length` | integer | 255 | Max subtitle character length (clamped to the `varchar(255)` column by `Web.Edit`) |
| `posts_max_content_length` | integer | 50000 | Max content character length; the editor refuses a longer save |
| `posts_max_tags` | integer | 20 | Max tags per post; the editor adds no tag past it at save, and never detaches one the post already has |

Settings are read and written through `PhoenixKit.Settings` (`*_with_module`
writers tag them with module `"posts"`).

PubSub topics: none.

## Database & migrations

`migration_module/0` returns `PhoenixKitPosts.Migrations` — a module-owned
versioned chain following core's dual-reader protocol
(`migrated_version/1` for migration context, `migrated_version_runtime/1`
for `mix phoenix_kit.update`, both read through core's
`PhoenixKit.Migrations.ModuleChain`, which raises when the catalog cannot be
read, never a guessed `0`; `up/1` re-reads the version before changing
anything). The installed version is tracked as a `pkpo_schema:<N>` `COMMENT
ON TABLE` marker on `phoenix_kit_posts` — this module's own hub table, the
anchor for the whole 13-table chain even though `phoenix_kit_post_tags` is
the one table in the set with no outgoing FK of its own. Varchar widths
come from each owning schema's `column_widths/0` (`Post`, `PostComment`,
`PostGroup`, `PostMention`, `PostTag`, `PostView`) — never a second
hard-coded number in the migration DDL.

Ownership unfolds in three phases:

- **Phase 0 (current)** — V1 is pure ADOPTION, not a create. Tables
  `phoenix_kit_posts`, `phoenix_kit_post_likes`, `phoenix_kit_post_dislikes`,
  `phoenix_kit_post_tags`, `phoenix_kit_post_tag_assignments`,
  `phoenix_kit_post_groups`, `phoenix_kit_post_group_assignments`,
  `phoenix_kit_post_media`, `phoenix_kit_post_mentions`,
  `phoenix_kit_post_views`, `phoenix_kit_post_comments`,
  `phoenix_kit_comment_likes` and `phoenix_kit_comment_dislikes` still ship
  in core's own chain (V135 baseline; `phoenix_kit_posts_slug_index` made
  UNIQUE by V167; the `(user_uuid, slug)` unique index on
  `phoenix_kit_post_groups` from V168; `phoenix_kit_posts.time_zone` from
  V185) on every install. V1 re-asserts that exact shape idempotently
  (every pkey, index, and the full 24-FK set) and stamps the marker.
  Because no shape changes, core's `ExpectedSchema` manifest stays
  accurate — no core release is required and there is no
  release-ordering hazard.
- **Phase 1 (a future V2+)** — the first real shape change (including
  closing the 5 known-gap unique constraints this module's schemas already
  assert via `unique_constraint/3` but core never backed with an index:
  `post_likes`/`post_dislikes`/`post_mentions` on `(post_uuid, user_uuid)`,
  `comment_likes`/`comment_dislikes` on `(comment_uuid, user_uuid)`)
  requires first adding the altered objects to core's manifest generator's
  `@excluded_exact` and regenerating `ExpectedSchema`, then raising this
  module's core floor to that release. Skipping that step means `mix
  phoenix_kit.repair` restores the old shape after every run.
- **Phase 2 (a future core baseline squash)** — once core stops creating
  these 13 tables for fresh installs, V1's `CREATE TABLE` statements become
  the only thing that ever creates them from scratch, which is why `up/1`
  already ensures `uuid_generate_v7()` (and its `pgcrypto` extension) exist
  rather than assuming core's chain provided them.

`down/1` can NEVER drop a table or a row in one, for any target including
`0` — it only unstamps (or re-stamps) the marker on `phoenix_kit_posts`.
There is deliberately no automated uninstall path; see README.md
"Removing this module" for the manual operator SQL. UUIDv7 PKs and
`use PhoenixKit.SchemaPrefix` on every table-backed schema.

## Testing

- Test DB `phoenix_kit_posts_test` (`MIX_TEST_PARTITION` appended);
  `PGDATABASE` overrides the name, `PGUSER` / `PGPASSWORD` / `PGHOST` the
  connection (defaults `postgres` / `postgres` / `localhost`), `PGPOOL` the
  pool size (default `schedulers_online() * 2`). `config/test.exs` also sets
  `config :phoenix_kit, repo: PhoenixKitPosts.Test.Repo`; without it
  `RepoHelper.repo/0` resolves nothing and the context is untestable.
- Two tiers. Unit tests (behaviour, core-pin and schema-prefix conformance,
  slug generation, `ScheduleInput` conversions, editor-mode normalization)
  run with no database. `:integration` tests use `PhoenixKitPosts.DataCase`
  and are excluded automatically when the DB is unreachable;
  `test_helper.exs` probes with `SELECT 1` first, because `start_link/0`
  succeeds lazily against a missing database.
- Schema: `PhoenixKit.Migration.ensure_current(TestRepo, log: false)` builds
  everything core owns, then this module's own chain on top
  (`PhoenixKitPosts.Migrations.up_statements/2`, executed directly against
  `TestRepo`). A `PhoenixKit.Migrations.BelowFloorError` is re-raised, not
  folded into "no database", so a core below the floor fails the run
  instead of skipping half of it. `Phoenix.PubSub` is started as
  `PhoenixKit.PubSub` because activity logging broadcasts.
- Support: `PhoenixKitPosts.Test.Repo`; `DataCase` with `user_fixture/1`
  (inserts a `PhoenixKit.Users.Auth.User` directly, skipping the
  rate-limited registration path), `post_fixture/2` (inserts directly so
  tests can set statuses and past `scheduled_at` values the changeset
  refuses), and `assert_activity_count/3` (counts rows in
  `phoenix_kit_activities`; a refute-shaped assertion would pass on a wholly
  broken activity pipeline).
- `test/integration/harness_test.exs` proves the repo, the tables and the
  activity table are wired before anything relies on them. Slug
  generation tests assert only what holds on every core version (ASCII
  cases), by design.
- Four source-level guards in `test/phoenix_kit_posts_test.exs` cover the two
  defect classes that produce no compile error and no runtime signal: every
  file calling `gettext/1` has the rebinding in its module (templates checked
  against their companion `.ex`); every `gettext("…")` literal in `lib/` is a
  msgid in `default.pot`, `ngettext` and calls broken over two lines
  included, and every `ngettext` plural a `msgid_plural` (the code-vs-catalogue diff — an empty-msgstr count
  cannot see a msgid that went to the wrong backend); `js_sources/0` points at
  a bundle that really is in `priv/` under a `PhoenixKitPosts*` global; and
  every `phx-hook="PhoenixKitPosts…"` in a template names a hook the bundle
  defines. All four fail when broken — verified by breaking them.
  Beside them, two catalogue guards: no template (`.html.heex` or a `~H`
  block) carries bare English text, beside an interpolation or alone, or a
  literal `title`/`placeholder`/`label`/`data-confirm`/… attribute (`<code>`
  examples excepted), and every `et`/`ru` message is translated, none fuzzy.
- `test/integration/migrations_build_alone_test.exs` builds this module's
  tables with its own chain only, in a scratch schema, and compares them with
  what core's chain builds (core's `PhoenixKit.TestSupport.ModuleChainCheck`).
  It is the exercise of V1's `CREATE TABLE` statements, which are no-ops on
  every install until core's Phase 2 squash.
  `test/integration/expected_schema_test.exs` checks this module's generated
  manifest (`PhoenixKitPosts.ExpectedSchema`) against the same kind of build.
- `test/phoenix_kit_posts/migrations_version_test.exs` pins what each form of
  the version marker reads as, a missing table included.
- `test/integration/column_width_test.exs` pins every writable
  `character varying(n)` column to its schema's `column_widths/0`. The bug
  class it guards is invisible without a DB: the changeset says `valid?` and
  Postgres raises `22001` on the insert.
- Known noise: a full-suite run may log one
  `Settings read for "posts_enabled" exited: {:shutdown, "owner ... exited"}`
  warning. It comes from the schema tests above running core's
  whole chain a second time (under its own prefix) — core's migrations write
  settings rows, and the read that follows can land after the test's sandbox
  owner is gone. `enabled?/0` rescues it to `false`, no test fails, and it
  does not appear when that file runs alone.

## Feature notes

None. Feature behaviour is documented in `@moduledoc`s and the comments beside
the code (`Post.changeset/2` for slug and schedule rules,
`PhoenixKitPosts.transition_to_public/2` for the publish compare-and-swap,
`Web.ScheduleInput` for the timezone round trip).

## Content-Security-Policy

The module works under a host policy that allows inline code by nonce only
(`script-src 'self' 'nonce-…'`, and the same for `style-src`); core's guide is
`guides/content-security-policy.md`. It writes no inline `<script>` / `<style>`
and no inline event handler of its own.

- **The post editor is Leaf, which renders an inline `<script>` and `<style>`
  of its own** (`web/edit.html.heex`), so the render passes
  `script_nonce={PhoenixKitPosts.Web.CSP.nonce(:script) || ""}` and
  `style_nonce={PhoenixKitPosts.Web.CSP.nonce(:style)}`. Every new Leaf render
  does the same.
- **Render Leaf as `<.leaf_editor>`** (imported from `Leaf`): it declares
  its attributes, so a misspelled or dropped one is a compile warning, which
  `--warnings-as-errors` fails. Leaf has declared `style_nonce` since 0.13.5.
  `<.live_component module={Leaf}>` takes any assign silently.
- **`Web.CSP` is the only caller of core's `PhoenixKitWeb.CSP`**.
  It folds a blank nonce into `nil`.
- **The nonces reach the editor both ways.** Leaf is part of the first (dead)
  render, covered by core's plug; after the socket connects core's admin live
  session (and `use PhoenixKitWeb, :live_view`) restores them. No view here is
  embedded with `live_render/3`, and there is no `<iframe srcdoc>`.
- **The comment composer on the post page is `phoenix_kit_comments`' own Leaf
  render**: its nonces are that package's concern, not this one's.
- No inline event handlers (`onclick=`, `onerror=` …), in markup or in HTML the
  bundle builds: no nonce covers an attribute. Use a `phx-` binding, or a hook /
  listener in `priv/static/assets/phoenix_kit_posts.js`.
- A new inline `<style>` / `<script>` carries the page's nonce, through
  `PhoenixKitPosts.Web.CSP.nonce/1`.
- A `<style>` / `<script>` the bundle creates is stamped before insertion:
  `window.PhoenixKitInternals && window.PhoenixKitInternals.adoptStyle && window.PhoenixKitInternals.adoptStyle(el)`.

Guarded by `test/csp_inline_tags_test.exs` (sources: inline tags, handlers, the
bundle, both attributes on every Leaf render) and
`test/integration/editor_csp_test.exs` (the rendered editor with and without
nonces, dead and connected render). Inline `style="…"` attributes are not covered yet.

## Versioning & releases

SemVer. The version is single-sourced in `mix.exs` (`@version`); `version/0`
reads it at compile time and the behaviour test asserts against
`Mix.Project.config()[:version]`, so nothing else needs bumping.

Release procedure (the steps the maintainer runs):

1. Bump `@version` in `mix.exs`; add a `CHANGELOG.md` entry headed `## x.y.z - YYYY-MM-DD`.
2. `mix precommit` clean.
3. Commit (`"Bump version to x.y.z"`) and push; verify the push landed.
4. `mix hex.publish`.
5. Tag, matching the form of the newest existing tag (`git tag --sort=-creatordate | head -1` shows it), and push the tag.
6. GitHub release via `gh release create` if the repo does those (`gh release list` shows whether it does).

Tags are immutable pointers: never tag before the commit is pushed and the
publish has succeeded.

## Pull requests & commits

- Commit messages start with an action verb (`Add`, `Update`, `Fix`, `Remove`, `Merge`).
- Version bumps and CHANGELOG entries land with the release commit on upstream, not in feature PRs.
- **PR reviews:** `dev_docs/pull_requests/{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` (`CLAUDE_REVIEW.md` for Claude). Severities: `BUG - CRITICAL/HIGH/MEDIUM`, `IMPROVEMENT - HIGH/MEDIUM`, `NITPICK`.
- **Every other review and note** (a release review, a review of direct commits, a handoff, a plan): see "dev_docs" below. `dev_docs/pull_requests/` holds pull requests only.

## dev_docs

Notes for people and agents working on this repository, laid out as in
core (`phoenix_kit`'s `dev_docs/README.md`). `dev_docs/README.md` has the
same table.

| What you are writing | Where it goes |
|---|---|
| A review of one pull request | `dev_docs/pull_requests/{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` |
| How the findings of a PR review were resolved | `FOLLOW_UP.md` in that PR's folder |
| A release review (everything since the last release, before the next) | `dev_docs/release_reviews/{version}/{AGENT}_REVIEW.md` |
| Any other review (direct commits, a batch of merges, a topic, a week) | `dev_docs/reviews/{YYYY-MM-DD}-{topic}/{AGENT}_REVIEW.md` |
| A handoff, or a bug report or spec sent by a host or another module | `dev_docs/handoffs/{YYYY-MM-DD}-{topic}.md` |
| The design of a change | `dev_docs/plans/{YYYY-MM-DD}-{topic}.md` |
| The diagnosis of one bug | `dev_docs/investigations/{YYYY-MM-DD}-{topic}.md` |
| A pattern checked across the codebase | `dev_docs/audits/{YYYY-MM-DD}-{topic}-audit.md` |
| How a part of the module works, for contributors | `dev_docs/guides/{YYYY-MM-DD}-{topic}.md` |

- ⚠️ **`dev_docs/pull_requests/` holds pull requests only.** Every folder in it starts with a real PR number. A review of anything that is not one PR goes to `release_reviews/` or `reviews/`. A review of several PRs at once writes one file per PR there and its summary in `reviews/`.
- **Only `pull_requests/` has a `{year}/` level.** `release_reviews/` is by version, bare as the tags are (`0.10.0`); `reviews/` by the day of the review and a topic (`2026-12-20-direct-commits`).
- **A release review is filed under the version it is for**, not under a date. The folder is made when the first review is written, and is used by every agent reviewing that release.
- **Each agent writes its own file** (`CLAUDE_REVIEW.md`, `CODEX_REVIEW.md`, `GEMINI_REVIEW.md`, …) and never edits another agent's. A second review of the same thing by the same agent is a new section in its own file, or a file with the date in its name (`CLAUDE_REVIEW_2026-09-16.md`).
- **A review is written to its file, not only said in the chat.** A review that fixed things names the commits.
- **Nothing is kept directly in `dev_docs/`** except `README.md` and `todos.md`. A note that fits no folder is a handoff.
- **Moving a document:** `git mv` it, then fix the links to it (`git grep` the old path: other reviews, `FOLLOW_UP.md` files, `CHANGELOG.md`, and comments in `lib/` and `test/`).
- ⚠️ **`dev_docs/` is never published.** The Hex package is `lib priv .formatter.exs mix.exs README.md CHANGELOG.md LICENSE` (`package/0` in `mix.exs`). A document a host application needs goes into `README.md` or a `@moduledoc`, never into `dev_docs/`.

## TODOs

- Drop or repurpose the legacy comment schemas (`PostComment`, `CommentLike`,
  `CommentDislike`) and `PostView`. Trigger: a core migration that retires
  the tables; until then leave the schemas so `Post` still compiles.
- Most `handle_event` clauses in the six LiveViews still match one params
  shape with no fallback, and `Web.GroupEdit`'s save has no rescue (the
  post editor's save has one): a crafted event payload (`search[query][]=x`,
  a save without its form key, a non-string `name`) crashes the LiveView.
  The posts list's query string and its filter/search events and the groups
  page's search event are hardened; the rest are not. Trigger: a hardening
  pass over the remaining events.
