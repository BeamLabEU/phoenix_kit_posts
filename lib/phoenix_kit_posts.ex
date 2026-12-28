defmodule PhoenixKitPosts do
  @moduledoc """
  Context for managing posts, likes, tags, and groups.

  Provides complete API for the social posts system including CRUD operations,
  counter cache management, tag assignment, and group organization.
  Comments are now handled by the standalone `PhoenixKitComments` module.

  ## Features

  - **Post Management**: Create, update, delete, publish, schedule posts
  - **Like System**: Like/unlike posts, check like status
  - **Comment System**: Nested threaded comments with unlimited depth
  - **Tag System**: Hashtag categorization with auto-slugification
  - **Group System**: User collections for organizing posts
  - **Media Attachments**: Multiple images per post with ordering
  - **Publishing**: Draft/public/unlisted/scheduled status management
  - **Analytics**: View tracking (future feature)

  ## Examples

      # Create a post
      {:ok, post} = PhoenixKitPosts.create_post(user_uuid, %{
        title: "My First Post",
        content: "Hello world!",
        type: "post",
        status: "draft"
      })

      # Publish a post
      {:ok, post} = PhoenixKitPosts.publish_post(post)

      # Like a post
      {:ok, like} = PhoenixKitPosts.like_post(post.uuid, user_uuid)

      # Create a group
      {:ok, group} = PhoenixKitPosts.create_group(user_uuid, %{
        name: "Travel Photos",
        description: "My adventures"
      })
  """

  use PhoenixKit.Module

  import Ecto.Query, warn: false
  require Logger

  alias PhoenixKit.Dashboard.Tab

  alias PhoenixKitPosts.{
    Access,
    Post,
    PostDislike,
    PostGroup,
    PostGroupAssignment,
    PostLike,
    PostMedia,
    PostMention,
    PostTag,
    PostTagAssignment,
    ScheduledPostHandler
  }

  alias PhoenixKit.ScheduledJobs
  alias PhoenixKit.Settings
  alias PhoenixKit.Users.Auth
  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKit.Utils.Date, as: UtilsDate
  alias PhoenixKit.Utils.UUID, as: UUIDUtils

  # ============================================================================
  # Module Status
  # ============================================================================

  @impl PhoenixKit.Module
  @doc """
  Checks if the Posts module is enabled.

  ## Examples

      iex> enabled?()
      true
  """
  def enabled? do
    Settings.get_boolean_setting("posts_enabled", true)
  rescue
    _ -> false
  end

  @impl PhoenixKit.Module
  @doc """
  Enables the Posts module.

  ## Examples

      iex> enable_system()
      {:ok, %Setting{}}
  """
  def enable_system do
    Settings.update_boolean_setting_with_module("posts_enabled", true, "posts")
  end

  @impl PhoenixKit.Module
  @doc """
  Disables the Posts module.

  ## Examples

      iex> disable_system()
      {:ok, %Setting{}}
  """
  def disable_system do
    Settings.update_boolean_setting_with_module("posts_enabled", false, "posts")
  end

  @impl PhoenixKit.Module
  @doc """
  Gets the current Posts module configuration and stats.

  ## Examples

      iex> get_config()
      %{enabled: true, total_posts: 42, published_posts: 30, ...}
  """
  def get_config do
    %{
      enabled: enabled?(),
      total_posts: count_posts(),
      published_posts: count_posts(status: "public"),
      draft_posts: count_posts(status: "draft"),
      likes_enabled: Settings.get_boolean_setting("posts_likes_enabled", true)
    }
  end

  # ============================================================================
  # Module Behaviour Callbacks
  # ============================================================================

  @impl PhoenixKit.Module
  def module_key, do: "posts"

  @impl PhoenixKit.Module
  def module_name, do: "Posts"

  @version Mix.Project.config()[:version]
  @impl PhoenixKit.Module
  def version, do: @version

  # phoenix_kit_posts' future shape now belongs to this chain — see
  # PhoenixKitPosts.Migrations. Core's V135/V167/V168/V185 baseline still
  # creates the V1-adopted shape on every install; nothing else changes.
  @impl PhoenixKit.Module
  def migration_module, do: PhoenixKitPosts.Migrations

  @doc """
  The manifest of this module's tables, for `mix phoenix_kit.repair` and
  `mix phoenix_kit.doctor`. The manifest module (`ExpectedSchema`) is generated
  from `PhoenixKitPosts.Migrations` and is not part of the public docs.
  """
  @impl PhoenixKit.Module
  def expected_schema, do: PhoenixKitPosts.ExpectedSchema

  @doc """
  The places in this module's tables that point at a stored file; see
  `PhoenixKitPosts.FileReferences`.
  """
  @impl PhoenixKit.Module
  def file_references, do: PhoenixKitPosts.FileReferences.pairs()

  @impl PhoenixKit.Module
  def permission_metadata do
    %{
      key: "posts",
      label: "Posts",
      icon: "hero-document-text",
      description: "Social posts, boards, likes, and comments",
      # The base key used to let its holder delete, publish and unpublish
      # anyone's post, see every draft with its author's email, and change
      # the module's settings. Those rights are split out here; Admin gets
      # them from core's boot-time auto-grant, Owner through "*", and
      # `migrate_legacy/0` carries every other role that already held
      # `posts`, so nobody loses access.
      sub_permissions: [
        %{
          key: "manage_all",
          label: "Manage everyone's posts",
          description:
            "Edit, delete, publish and unpublish posts written by other users, and edit or delete their groups"
        },
        %{
          key: "view_all",
          label: "See everyone's posts",
          description:
            "See other users' drafts and unpublished posts, and the email address of every post's author"
        },
        %{
          key: "settings",
          label: "Change the module's settings",
          description: "Open and save the Posts settings page"
        }
      ]
    }
  end

  # One flag per sub-key, so a later split gets its own pass.
  @sub_key_backfills [
    {"posts.manage_all", "posts_manage_all_backfilled"},
    {"posts.view_all", "posts_view_all_backfilled"},
    {"posts.settings", "posts_settings_backfilled"}
  ]

  @doc """
  One-time data repairs, run by core at every boot.

  Grants each sub-permission split out of the base `posts` key
  (`posts.manage_all`, `posts.view_all`, `posts.settings`) once to every role
  that already holds `posts`, so the split takes nothing away. Each pass has
  its own flag and is retried on the next boot when it did not finish; see
  `PhoenixKitPosts.PermissionBackfill`.
  """
  @impl PhoenixKit.Module
  def migrate_legacy do
    results =
      Enum.map(@sub_key_backfills, fn {key, flag} ->
        PhoenixKitPosts.PermissionBackfill.run(module_key(), key, flag)
      end)

    Enum.find(results, :ok, &(&1 != :ok))
  end

  @impl PhoenixKit.Module
  def admin_tabs do
    [
      Tab.new!(
        id: :admin_posts,
        label: "Posts",
        icon: "hero-document-text",
        path: "posts",
        priority: 580,
        level: :admin,
        permission: "posts",
        match: :prefix,
        group: :admin_modules,
        subtab_display: :when_active,
        highlight_with_subtabs: false,
        live_view: {PhoenixKitPosts.Web.Posts, :index}
      ),
      Tab.new!(
        id: :admin_posts_all,
        label: "All Posts",
        icon: "hero-newspaper",
        path: "posts",
        priority: 581,
        level: :admin,
        permission: "posts",
        parent: :admin_posts,
        match: :exact,
        live_view: {PhoenixKitPosts.Web.Posts, :index}
      ),
      Tab.new!(
        id: :admin_posts_groups,
        label: "Groups",
        icon: "hero-folder",
        path: "posts/groups",
        priority: 582,
        level: :admin,
        permission: "posts",
        parent: :admin_posts,
        live_view: {PhoenixKitPosts.Web.Groups, :index}
      ),
      # Hidden tabs for CRUD pages
      Tab.new!(
        id: :admin_posts_new,
        label: "New Post",
        path: "posts/new",
        level: :admin,
        permission: "posts",
        parent: :admin_posts,
        visible: false,
        live_view: {PhoenixKitPosts.Web.Edit, :new}
      ),
      Tab.new!(
        id: :admin_posts_edit,
        label: "Edit Post",
        path: "posts/:id/edit",
        level: :admin,
        permission: "posts",
        parent: :admin_posts,
        visible: false,
        live_view: {PhoenixKitPosts.Web.Edit, :edit}
      ),
      Tab.new!(
        id: :admin_posts_details,
        label: "Post Details",
        path: "posts/:id",
        level: :admin,
        permission: "posts",
        parent: :admin_posts,
        visible: false,
        live_view: {PhoenixKitPosts.Web.Details, :show}
      ),
      Tab.new!(
        id: :admin_posts_group_new,
        label: "New Group",
        path: "posts/groups/new",
        level: :admin,
        permission: "posts",
        parent: :admin_posts,
        visible: false,
        live_view: {PhoenixKitPosts.Web.GroupEdit, :new}
      ),
      Tab.new!(
        id: :admin_posts_group_edit,
        label: "Edit Group",
        path: "posts/groups/:id/edit",
        level: :admin,
        permission: "posts",
        parent: :admin_posts,
        visible: false,
        live_view: {PhoenixKitPosts.Web.GroupEdit, :edit}
      )
    ]
  end

  @impl PhoenixKit.Module
  def settings_tabs do
    [
      Tab.new!(
        id: :admin_settings_posts,
        label: "Posts",
        icon: "hero-newspaper",
        path: "posts",
        priority: 922,
        level: :admin,
        parent: :admin_settings,
        permission: "posts.settings",
        live_view: {PhoenixKitPosts.Web.Settings, :index}
      )
    ]
  end

  @impl PhoenixKit.Module
  def css_sources, do: [:phoenix_kit_posts]

  # The post editor's media inserter. A LiveView hook has to be in the host's
  # LiveSocket when it is CONSTRUCTED, so it cannot come from an inline
  # <script> in a template: morphdom never executes a script tag it inserts,
  # which is why `window.postsEditorInsertMedia` was dead after every
  # live_redirect into the editor. Core's :phoenix_kit_js_sources compiler
  # folds this bundle's global into window.PhoenixKitHooks.
  #
  # `@impl` is safe here: the core floor is 2.16, which declares the callback.
  @impl PhoenixKit.Module
  def js_sources do
    [
      %{
        app: :phoenix_kit_posts,
        file: "static/assets/phoenix_kit_posts.js",
        global: "PhoenixKitPostsHooks"
      }
    ]
  end

  # ============================================================================
  # CRUD Operations
  # ============================================================================

  @doc """
  Creates a new post.

  ## Parameters

  - `user_uuid` - Owner UUID (UUIDv7 string)
  - `attrs` - Post attributes (title, content, type, status, etc.)

  ## Examples

      iex> create_post("019145a1-...", %{title: "Test", content: "Content", type: "post"})
      {:ok, %Post{}}

      iex> create_post("019145a1-...", %{title: "", content: ""})
      {:error, %Ecto.Changeset{}}
  """
  def create_post(user_uuid, attrs) when is_binary(user_uuid) do
    create_post_with_uuid(user_uuid, attrs)
  end

  defp create_post_with_uuid(user_uuid, attrs) do
    case Auth.get_user(user_uuid) do
      %{uuid: uuid} ->
        attrs = put_owner(attrs, uuid)

        result =
          %Post{}
          |> Post.changeset(attrs)
          |> repo().insert()

        with {:ok, post} <- result do
          log_post_activity("post.created", post.uuid, post.title, actor_uuid: uuid)
        end

        result

      nil ->
        {:error, :user_not_found}
    end
  end

  @doc """
  Updates an existing post.

  ## Parameters

  - `post` - Post struct to update
  - `attrs` - Attributes to update

  ## Examples

      iex> update_post(post, %{title: "Updated Title"})
      {:ok, %Post{}}

      iex> update_post(post, %{title: ""})
      {:error, %Ecto.Changeset{}}
  """
  def update_post(%Post{} = post, attrs) do
    post
    |> Post.changeset(attrs)
    |> repo().update()
  end

  @doc """
  Deletes a post and all related data (cascades to media, likes, comments, etc.).

  ## Parameters

  - `post` - Post struct to delete

  ## Examples

      iex> delete_post(post)
      {:ok, %Post{}}

      iex> delete_post(post)
      {:error, %Ecto.Changeset{}}
  """
  def delete_post(%Post{} = post, opts \\ []) do
    # The FK cascade removes the post's tag and group assignments without
    # telling the counters that count them, and nothing else would cancel a
    # pending publish job, which would then fail on a post that is gone.
    result =
      repo().transaction(fn ->
        ScheduledJobs.cancel_jobs_for_resource("post", post.uuid)
        release_assignment_counters(post.uuid)

        case repo().delete(post) do
          {:ok, deleted} -> deleted
          {:error, changeset} -> repo().rollback(changeset)
        end
      end)

    with {:ok, deleted} <- result do
      log_post_activity("post.deleted", deleted.uuid, deleted.title, actor_opts(post, opts))
    end

    result
  end

  defp release_assignment_counters(post_uuid) do
    tag_uuids = from(a in PostTagAssignment, where: a.post_uuid == ^post_uuid, select: a.tag_uuid)

    from(t in PostTag, where: t.uuid in subquery(tag_uuids) and t.usage_count > 0)
    |> repo().update_all(inc: [usage_count: -1])

    group_uuids =
      from(a in PostGroupAssignment, where: a.post_uuid == ^post_uuid, select: a.group_uuid)

    from(g in PostGroup, where: g.uuid in subquery(group_uuids) and g.post_count > 0)
    |> repo().update_all(inc: [post_count: -1])
  end

  @doc """
  Gets a single post by ID with optional preloads.

  Raises `Ecto.NoResultsError` if post not found.

  ## Parameters

  - `id` - Post ID (UUIDv7)
  - `opts` - Options
    - `:preload` - List of associations to preload

  ## Examples

      iex> get_post!("018e3c4a-...")
      %Post{}

      iex> get_post!("018e3c4a-...", preload: [:user, :media, :tags])
      %Post{user: %User{}, media: [...], tags: [...]}

      iex> get_post!("nonexistent")
      ** (Ecto.NoResultsError)
  """
  def get_post!(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    Post
    |> repo().get!(id)
    |> repo().preload(preloads)
  end

  @doc """
  Gets a single post by ID with optional preloads.

  Returns `nil` if post not found.

  ## Parameters

  - `id` - Post ID (UUIDv7)
  - `opts` - Options
    - `:preload` - List of associations to preload

  ## Examples

      iex> get_post("018e3c4a-...")
      %Post{}

      iex> get_post("018e3c4a-...", preload: [:user, :media, :tags])
      %Post{user: %User{}, media: [...], tags: [...]}

      iex> get_post("nonexistent")
      nil
  """
  def get_post(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    case repo().get(Post, id) do
      nil -> nil
      post -> repo().preload(post, preloads)
    end
  end

  @doc """
  Gets a single post by slug.

  ## Parameters

  - `slug` - Post slug (e.g., "my-first-post")
  - `opts` - Options
    - `:preload` - List of associations to preload

  ## Examples

      iex> get_post_by_slug("my-first-post")
      %Post{}

      iex> get_post_by_slug("nonexistent")
      nil
  """
  def get_post_by_slug(slug, opts \\ []) when is_binary(slug) do
    preloads = Keyword.get(opts, :preload, [])

    Post
    |> where([p], p.slug == ^slug)
    |> repo().one()
    |> case do
      nil -> nil
      post -> repo().preload(post, preloads)
    end
  end

  # The most targets one `resolve_wiki_targets/2` call looks up. The editor
  # sends what the client found, so the list is client-controlled; a target
  # past the cap is left out of the answer.
  @max_wiki_targets 200

  # A target longer than this can never match. It is compared against `slug`
  # and `lower(title)`, and `varchar(n)` bounds CHARACTERS, not bytes: a UTF-8
  # character is up to 4 bytes, so a full 255-character emoji title is 1020
  # bytes. Case mapping never merges characters, so a name whose downcased
  # form equals `lower(title)` has at most as many characters as the title.
  # The list is client-controlled, so the bound keeps one forged
  # `resolve_links` event from shipping megabytes of targets to Postgres.
  @max_wiki_target_bytes 4 * max(Post.column_widths().slug, Post.column_widths().title)

  @doc """
  Resolves wiki-link targets (the `Target` of `[[Target]]` in post content)
  to posts, in one query.

  A target matches a post by slug first (unambiguous), then by title,
  case-insensitively (what a writer actually types between the brackets).
  Surrounding whitespace and a `#heading` suffix are ignored. When several
  posts share a title the oldest wins, so the answer does not change as
  posts are added.

  Returns `%{target => %Post{} | nil}` with one entry for every binary in
  `targets` (at most #{@max_wiki_targets}; the rest are left out). A target
  too long to equal a `slug` or `lower(title)` resolves to `nil` without
  reaching the database.

  ## Options

    - `:visible_to` - as in `list_posts/1`; a post the viewer may not see
      resolves to `nil`, so a link never reveals that it exists
  """
  def resolve_wiki_targets(targets, opts \\ []) when is_list(targets) do
    names =
      targets
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()
      |> Enum.take(@max_wiki_targets)
      |> Map.new(&{&1, wiki_target_name(&1)})

    lookups =
      names
      |> Map.values()
      |> Enum.reject(&(&1 == "" or byte_size(&1) > @max_wiki_target_bytes))
      |> Enum.uniq()

    {by_slug, by_title} = wiki_target_posts(lookups, Keyword.get(opts, :visible_to, :all))

    Map.new(names, fn {target, name} ->
      {target, Map.get(by_slug, name) || Map.get(by_title, String.downcase(name))}
    end)
  end

  @doc """
  The name a wiki-link target refers to: trimmed, without a `#heading`.
  `"My Post#Intro"` and `" My Post "` both name `"My Post"`.
  """
  def wiki_target_name(target) when is_binary(target) do
    target |> String.split("#", parts: 2) |> hd() |> String.trim()
  end

  defp wiki_target_posts([], _visible_to), do: {%{}, %{}}

  defp wiki_target_posts(names, visible_to) do
    lowered = names |> Enum.map(&String.downcase/1) |> Enum.uniq()

    rows =
      from(p in Post,
        where: p.slug in ^names or fragment("lower(?)", p.title) in ^lowered,
        order_by: [asc: p.inserted_at, asc: p.uuid],
        select: {p, fragment("lower(?)", p.title)}
      )
      |> maybe_filter_visible_to(visible_to)
      |> repo().all()

    by_slug = Map.new(rows, fn {post, _} -> {post.slug, post} end)

    # Oldest first, so `Map.put_new/3` keeps the oldest post per title.
    by_title =
      Enum.reduce(rows, %{}, fn {post, title}, acc -> Map.put_new(acc, title, post) end)

    {by_slug, by_title}
  end

  @doc """
  Lists posts with optional filtering and pagination.

  ## Parameters

  - `opts` - Options
    - `:user_uuid` - Filter by user
    - `:visible_to` - A user uuid: keep only that user's own posts and
      published (`public`/`unlisted`) posts of others. The admin list passes
      it for a viewer without `posts.view_all` (see `PhoenixKitPosts.Access`)
    - `:status` - Filter by status (draft/public/unlisted/scheduled)
    - `:type` - Filter by type (post/snippet/repost)
    - `:group_uuid` - Only posts in this group (board)
    - `:tag_uuid` - Only posts carrying this tag
    - `:search` - Search in title and content
    - `:page` - Page number (default: 1)
    - `:per_page` - Items per page (default: 20)
    - `:preload` - Associations to preload

  ## Examples

      iex> list_posts()
      [%Post{}, ...]

      iex> list_posts(status: "public", page: 1, per_page: 10)
      [%Post{}, ...]

      iex> list_posts(user_uuid: "018e3c4a-9f6b-7890-abcd-ef1234567890", type: "post")
      [%Post{}, ...]
  """
  def list_posts(opts \\ []) do
    user_uuid = Keyword.get(opts, :user_uuid)
    status = Keyword.get(opts, :status)
    type = Keyword.get(opts, :type)
    search = Keyword.get(opts, :search)
    page = Keyword.get(opts, :page)
    per_page = Keyword.get(opts, :per_page)
    preloads = Keyword.get(opts, :preload, [])

    Post
    |> maybe_filter_by_user(user_uuid)
    |> maybe_filter_visible_to(Keyword.get(opts, :visible_to, :all))
    |> maybe_filter_by_status(status)
    |> maybe_filter_by_type(type)
    |> maybe_filter_by_group(Keyword.get(opts, :group_uuid))
    |> maybe_filter_by_tag(Keyword.get(opts, :tag_uuid))
    |> maybe_search(search)
    |> order_by([p], desc: p.inserted_at)
    |> maybe_paginate(page, per_page)
    |> repo().all()
    |> repo().preload(preloads)
  end

  @doc """
  Counts posts matching the given filter options.

  Accepts the same filter options as `list_posts/1` (`:user_uuid`, `:visible_to`, `:status`,
  `:type`, `:group_uuid`, `:tag_uuid`, `:search`)
  but ignores pagination options.
  """
  def count_posts(opts \\ []) do
    user_uuid = Keyword.get(opts, :user_uuid)
    status = Keyword.get(opts, :status)
    type = Keyword.get(opts, :type)
    search = Keyword.get(opts, :search)

    Post
    |> maybe_filter_by_user(user_uuid)
    |> maybe_filter_visible_to(Keyword.get(opts, :visible_to, :all))
    |> maybe_filter_by_status(status)
    |> maybe_filter_by_type(type)
    |> maybe_filter_by_group(Keyword.get(opts, :group_uuid))
    |> maybe_filter_by_tag(Keyword.get(opts, :tag_uuid))
    |> maybe_search(search)
    |> repo().aggregate(:count)
  rescue
    _ -> 0
  end

  @doc """
  Lists user's posts.

  ## Parameters

  - `user_uuid` - User UUID (UUIDv7 string)
  - `opts` - See `list_posts/1` for options

  ## Examples

      iex> list_user_posts("019145a1-...")
      [%Post{}, ...]
  """
  def list_user_posts(user_uuid, opts \\ [])

  def list_user_posts(user_uuid, opts) when is_binary(user_uuid) do
    list_posts(Keyword.put(opts, :user_uuid, user_uuid))
  end

  @doc """
  Lists public posts only.

  ## Parameters

  - `opts` - See `list_posts/1` for options

  ## Examples

      iex> list_public_posts()
      [%Post{}, ...]
  """
  def list_public_posts(opts \\ []) do
    opts = Keyword.put(opts, :status, "public")
    list_posts(opts)
  end

  # ============================================================================
  # Publishing Operations
  # ============================================================================

  @statuses_publishable_from ~w(draft scheduled unlisted)

  @doc """
  Publishes a post (makes it public).

  Sets status to "public" and published_at to current time. Always returns
  `{:ok, post}` for a post that is public afterwards, whether this call is what
  made it so or not.

  ## Options

    * `:only_if` — statuses this call may publish *from*, defaulting to
      `#{inspect(@statuses_publishable_from)}`. The scheduled paths narrow it to
      `["scheduled"]` so a post an author has since moved back to draft is not
      published by a sweep or an Oban retry.

  ## Examples

      iex> publish_post(post)
      {:ok, %Post{status: "public"}}
  """
  def publish_post(%Post{} = post, opts \\ []) do
    case transition_to_public(post, opts) do
      {:published, published} -> {:ok, published}
      {:noop, current} -> {:ok, current}
      {:error, reason} -> {:error, reason}
    end
  end

  # Single-statement compare-and-swap, so exactly one caller wins the
  # transition no matter how many hold the same stale struct.
  #
  # The guard used to read `post.status` — the in-memory copy. Two callers each
  # holding a struct that still said "scheduled" therefore both believed they
  # had made the transition and both logged it, and there are two of them by
  # design: `process_scheduled_posts/0` runs from this module's own cron worker
  # AND from core's `ProcessScheduledJobsWorker` catch-up. Moving the predicate
  # into the WHERE makes the database settle it.
  #
  # Built on `Post` rather than raw SQL so `use PhoenixKit.SchemaPrefix` keeps
  # targeting the installed schema on a prefixed install.
  defp transition_to_public(%Post{} = post, opts) do
    from_statuses = opts |> Keyword.get(:only_if, @statuses_publishable_from) |> List.wrap()
    now = UtilsDate.utc_now()

    query =
      from(p in Post,
        where: p.uuid == ^post.uuid,
        where: p.status in ^from_statuses,
        select: p
      )

    # `update_all` does not run changesets, so `updated_at` is set by hand.
    # Nothing else is lost: the touched fields are literals, `validate_*` has
    # nothing to say about them, and going around `Post.changeset/2` is also
    # what stops publishing from regenerating the slug.
    case repo().update_all(query, set: [status: "public", published_at: now, updated_at: now]) do
      {1, [published]} ->
        log_post_activity(
          "post.published",
          published.uuid,
          published.title,
          actor_opts(post, opts)
        )

        {:published, published}

      {0, _} ->
        # Lost the race, or the post left the publishable set. Never an error:
        # the scheduled handler turns {:error, _} into a failed job, and a
        # no-op is not a failure. Reloaded rather than echoing the caller's
        # struct, which still carries the pre-publish status.
        case repo().get(Post, post.uuid) do
          nil -> {:error, :not_found}
          current -> {:noop, current}
        end
    end
  end

  @doc """
  Schedules a post for future publishing.

  Updates the post status to "scheduled" and creates an entry in the
  scheduled jobs table for execution by the cron worker.

  ## Parameters

  - `post` - Post to schedule
  - `scheduled_at` - DateTime to publish at (must be in future)
  - `attrs` - Additional attributes to update (title, content, etc.)
  - `opts` - Options
    - `:created_by_uuid` - UUID of user scheduling the post

  ## Examples

      iex> schedule_post(post, ~U[2025-12-31 09:00:00Z])
      {:ok, %Post{status: "scheduled"}}

      iex> schedule_post(post, ~U[2025-12-31 09:00:00Z], %{title: "New Title"})
      {:ok, %Post{status: "scheduled", title: "New Title"}}
  """
  def schedule_post(%Post{} = post, %DateTime{} = scheduled_at, attrs \\ %{}, opts \\ []) do
    repo().transaction(fn ->
      # Merge additional attrs with status and scheduled_at
      update_attrs =
        attrs
        |> Map.new(fn {k, v} -> {to_string(k), v} end)
        |> Map.merge(%{"status" => "scheduled", "scheduled_at" => scheduled_at})

      # Update the post with all attrs
      case update_post(post, update_attrs) do
        {:ok, updated_post} ->
          Logger.debug("Posts.schedule_post: Post status updated to 'scheduled'")

          # Cancel any existing pending scheduled jobs for this post
          {cancelled_count, _} = ScheduledJobs.cancel_jobs_for_resource("post", post.uuid)

          if cancelled_count > 0 do
            Logger.debug(
              "Posts.schedule_post: Cancelled #{cancelled_count} existing scheduled job(s)"
            )
          end

          # Create new scheduled job entry with useful context
          job_args = %{
            "post_title" => updated_post.title,
            "post_type" => updated_post.type,
            "post_status" => updated_post.status,
            "scheduled_for" => DateTime.to_iso8601(scheduled_at)
          }

          case ScheduledJobs.schedule_job(
                 ScheduledPostHandler,
                 post.uuid,
                 scheduled_at,
                 job_args,
                 opts
               ) do
            {:ok, job} ->
              Logger.info(
                "Posts.schedule_post: Created scheduled job #{job.id} for post #{post.uuid}"
              )

              updated_post

            {:error, reason} ->
              Logger.error(
                "Posts.schedule_post: Failed to create scheduled job: #{inspect(reason)}"
              )

              repo().rollback(reason)
          end

        {:error, changeset} ->
          Logger.error("Posts.schedule_post: Failed to update post: #{inspect(changeset.errors)}")
          repo().rollback(changeset)
      end
    end)
  end

  @doc """
  Unschedules a post, reverting it to draft status.

  Cancels any pending scheduled jobs for this post.

  ## Parameters

  - `post` - Post to unschedule

  ## Examples

      iex> unschedule_post(post)
      {:ok, %Post{status: "draft"}}
  """
  def unschedule_post(%Post{} = post) do
    repo().transaction(fn ->
      # Cancel any pending scheduled jobs
      ScheduledJobs.cancel_jobs_for_resource("post", post.uuid)

      # Revert to draft status
      case update_post(post, %{status: "draft", scheduled_at: nil}) do
        {:ok, updated_post} -> updated_post
        {:error, changeset} -> repo().rollback(changeset)
      end
    end)
  end

  @doc """
  Reverts a post to draft status.

  ## Examples

      iex> draft_post(post)
      {:ok, %Post{status: "draft"}}
  """
  def draft_post(%Post{} = post) do
    update_post(post, %{status: "draft"})
  end

  @doc """
  Processes scheduled posts that are ready to be published.

  Finds all posts with status "scheduled" where scheduled_at <= now,
  and publishes them. Returns list of published posts.

  Should be called periodically (e.g., via Oban job every minute).

  ## Examples

      iex> process_scheduled_posts()
      {:ok, 2}
  """
  def process_scheduled_posts do
    now = UtilsDate.utc_now()

    posts_to_publish =
      from(p in Post,
        where: p.status == "scheduled",
        where: p.scheduled_at <= ^now
      )
      |> repo().all(log: false)

    # Counting `{:ok, _}` would count the losers too, since a post another
    # sweep just published still returns {:ok, _} — correct for the caller,
    # wrong for a tally of what this run did. Only a winner is counted.
    #
    # `only_if: ["scheduled"]` narrows the transition to the reason this sweep
    # exists. A post moved back to draft between the select above and the
    # update must not be published by it.
    published_count =
      Enum.count(posts_to_publish, fn post ->
        match?({:published, _}, transition_to_public(post, only_if: ["scheduled"]))
      end)

    {:ok, published_count}
  end

  # ============================================================================
  # Counter Cache Operations
  # ============================================================================

  @doc """
  Increments the like counter for a post.

  ## Examples

      iex> increment_like_count(post)
      {1, nil}
  """
  def increment_like_count(%Post{uuid: id}) do
    from(p in Post, where: p.uuid == ^id)
    |> repo().update_all(inc: [like_count: 1])
  end

  @doc """
  Decrements the like counter for a post.

  ## Examples

      iex> decrement_like_count(post)
      {1, nil}
  """
  def decrement_like_count(%Post{uuid: id}) do
    from(p in Post, where: p.uuid == ^id and p.like_count > 0)
    |> repo().update_all(inc: [like_count: -1])
  end

  @doc """
  Increments the dislike counter for a post.

  ## Examples

      iex> increment_dislike_count(post)
      {1, nil}
  """
  def increment_dislike_count(%Post{uuid: id}) do
    from(p in Post, where: p.uuid == ^id)
    |> repo().update_all(inc: [dislike_count: 1])
  end

  @doc """
  Decrements the dislike counter for a post.

  ## Examples

      iex> decrement_dislike_count(post)
      {1, nil}
  """
  def decrement_dislike_count(%Post{uuid: id}) do
    from(p in Post, where: p.uuid == ^id and p.dislike_count > 0)
    |> repo().update_all(inc: [dislike_count: -1])
  end

  @doc """
  Increments the comment counter for a post.

  ## Examples

      iex> increment_comment_count(post)
      {1, nil}
  """
  def increment_comment_count(%Post{uuid: id}) do
    from(p in Post, where: p.uuid == ^id)
    |> repo().update_all(inc: [comment_count: 1])
  end

  @doc """
  Decrements the comment counter for a post.

  ## Examples

      iex> decrement_comment_count(post)
      {1, nil}
  """
  def decrement_comment_count(%Post{uuid: id}) do
    from(p in Post, where: p.uuid == ^id and p.comment_count > 0)
    |> repo().update_all(inc: [comment_count: -1])
  end

  @doc """
  Increments the view counter for a post.

  ## Examples

      iex> increment_view_count(post)
      {1, nil}
  """
  def increment_view_count(%Post{uuid: id}) do
    from(p in Post, where: p.uuid == ^id)
    |> repo().update_all(inc: [view_count: 1])
  end

  # ============================================================================
  # Like Operations
  # ============================================================================

  @doc """
  User likes a post.

  Creates a like record and increments the post's like counter.
  Returns error if user already liked the post.
  """
  def like_post(post_uuid, user_uuid) when is_binary(user_uuid) do
    if UUIDUtils.valid?(user_uuid) do
      result = do_like_post(post_uuid, user_uuid)

      with {:ok, _like} <- result do
        log_post_activity("post.liked", post_uuid, nil, actor_uuid: user_uuid)
      end

      result
    else
      {:error, :invalid_user_uuid}
    end
  end

  # The (post_uuid, user_uuid) unique index the like and dislike changesets
  # name does not exist yet (a V2 item of this module's chain), so the
  # one-per-user rule is kept here: a reaction that is already there is
  # refused before the insert, and removal deletes every row of the pair and
  # lowers the counter by what was deleted, so a duplicate left by two
  # simultaneous clicks can still be removed. The post row is locked first,
  # which queues those two clicks behind each other.
  defp do_like_post(post_uuid, user_uuid) do
    repo().transaction(fn ->
      lock_post(post_uuid)

      # Remove existing dislike if present (mutual exclusion)
      remove_reactions(PostDislike, :dislike_count, post_uuid, user_uuid)

      if reaction_exists?(PostLike, post_uuid, user_uuid), do: repo().rollback(:already_liked)

      case %PostLike{}
           |> PostLike.changeset(%{
             post_uuid: post_uuid,
             user_uuid: user_uuid
           })
           |> repo().insert() do
        {:ok, like} ->
          increment_like_count(%Post{uuid: post_uuid})
          like

        {:error, changeset} ->
          repo().rollback(changeset)
      end
    end)
  end

  @doc """
  User unlikes a post.

  Deletes the like record and decrements the post's like counter.
  Returns error if like doesn't exist.
  """
  def unlike_post(post_uuid, user_uuid) when is_binary(user_uuid) do
    if UUIDUtils.valid?(user_uuid) do
      do_unlike_post(post_uuid, user_uuid)
    else
      {:error, :invalid_user_uuid}
    end
  end

  defp do_unlike_post(post_uuid, user_uuid) do
    repo().transaction(fn ->
      lock_post(post_uuid)

      case remove_reactions(PostLike, :like_count, post_uuid, user_uuid) do
        [] -> repo().rollback(:not_found)
        [like | _] -> like
      end
    end)
  end

  defp lock_post(post_uuid) do
    repo().one(from(p in Post, where: p.uuid == ^post_uuid, select: p.uuid, lock: "FOR UPDATE"))
  end

  defp reaction_exists?(schema, post_uuid, user_uuid) do
    repo().exists?(
      from(r in schema, where: r.post_uuid == ^post_uuid and r.user_uuid == ^user_uuid)
    )
  end

  # Deletes every row of the pair and lowers the post's counter by the number
  # deleted, never below zero. Returns the deleted rows.
  defp remove_reactions(schema, counter, post_uuid, user_uuid) do
    {count, removed} =
      from(r in schema,
        where: r.post_uuid == ^post_uuid and r.user_uuid == ^user_uuid,
        select: r
      )
      |> repo().delete_all()

    if count > 0, do: lower_counter(counter, post_uuid, count)

    removed
  end

  defp lower_counter(:like_count, post_uuid, by) do
    from(p in Post,
      where: p.uuid == ^post_uuid,
      update: [set: [like_count: fragment("GREATEST(? - ?, 0)", p.like_count, ^by)]]
    )
    |> repo().update_all([])
  end

  defp lower_counter(:dislike_count, post_uuid, by) do
    from(p in Post,
      where: p.uuid == ^post_uuid,
      update: [set: [dislike_count: fragment("GREATEST(? - ?, 0)", p.dislike_count, ^by)]]
    )
    |> repo().update_all([])
  end

  @doc """
  Checks if a user has liked a post.
  """
  def post_liked_by?(post_uuid, user_uuid) when is_binary(user_uuid) do
    if UUIDUtils.valid?(user_uuid) do
      repo().exists?(
        from(l in PostLike, where: l.post_uuid == ^post_uuid and l.user_uuid == ^user_uuid)
      )
    else
      false
    end
  end

  @doc """
  Lists all likes for a post.
  """
  def list_post_likes(post_uuid, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    from(l in PostLike, where: l.post_uuid == ^post_uuid, order_by: [desc: l.inserted_at])
    |> repo().all()
    |> repo().preload(preloads)
  end

  # ============================================================================
  # Post Dislike Operations
  # ============================================================================

  @doc """
  User dislikes a post.
  """
  def dislike_post(post_uuid, user_uuid) when is_binary(user_uuid) do
    if UUIDUtils.valid?(user_uuid) do
      do_dislike_post(post_uuid, user_uuid)
    else
      {:error, :invalid_user_uuid}
    end
  end

  defp do_dislike_post(post_uuid, user_uuid) do
    repo().transaction(fn ->
      lock_post(post_uuid)

      # Remove existing like if present (mutual exclusion)
      remove_reactions(PostLike, :like_count, post_uuid, user_uuid)

      if reaction_exists?(PostDislike, post_uuid, user_uuid),
        do: repo().rollback(:already_disliked)

      case %PostDislike{}
           |> PostDislike.changeset(%{
             post_uuid: post_uuid,
             user_uuid: user_uuid
           })
           |> repo().insert() do
        {:ok, dislike} ->
          increment_dislike_count(%Post{uuid: post_uuid})
          dislike

        {:error, changeset} ->
          repo().rollback(changeset)
      end
    end)
  end

  @doc """
  User removes dislike from a post.
  """
  def undislike_post(post_uuid, user_uuid) when is_binary(user_uuid) do
    if UUIDUtils.valid?(user_uuid) do
      do_undislike_post(post_uuid, user_uuid)
    else
      {:error, :invalid_user_uuid}
    end
  end

  defp do_undislike_post(post_uuid, user_uuid) do
    repo().transaction(fn ->
      lock_post(post_uuid)

      case remove_reactions(PostDislike, :dislike_count, post_uuid, user_uuid) do
        [] -> repo().rollback(:not_found)
        [dislike | _] -> dislike
      end
    end)
  end

  @doc """
  Checks if a user has disliked a post.
  """
  def post_disliked_by?(post_uuid, user_uuid) when is_binary(user_uuid) do
    if UUIDUtils.valid?(user_uuid) do
      repo().exists?(
        from(d in PostDislike, where: d.post_uuid == ^post_uuid and d.user_uuid == ^user_uuid)
      )
    else
      false
    end
  end

  @doc """
  Lists all dislikes for a post.
  """
  def list_post_dislikes(post_uuid, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    from(d in PostDislike, where: d.post_uuid == ^post_uuid, order_by: [desc: d.inserted_at])
    |> repo().all()
    |> repo().preload(preloads)
  end

  # ============================================================================
  # Comment Resource Handler Callbacks
  # ============================================================================

  @doc """
  Callback invoked by the Comments module when a comment is created on a post.
  Increments the post's denormalized comment_count.
  """
  def on_comment_created("post", resource_uuid, _comment) do
    increment_comment_count(%Post{uuid: resource_uuid})
    :ok
  end

  def on_comment_created(_resource_type, _resource_uuid, _comment), do: :ok

  @doc """
  Callback invoked by the Comments module when a comment is deleted from a post.
  Decrements the post's denormalized comment_count.
  """
  def on_comment_deleted("post", resource_uuid, _comment) do
    decrement_comment_count(%Post{uuid: resource_uuid})
    :ok
  end

  def on_comment_deleted(_resource_type, _resource_uuid, _comment), do: :ok

  @doc """
  Resolves post titles and admin paths for a list of resource IDs.

  Called by the Comments module to display resource context in the admin UI.
  Returns a map of `resource_uuid => %{title: ..., path: ...}`.
  """
  def resolve_comment_resources(resource_uuids) when is_list(resource_uuids) do
    from(p in Post, where: p.uuid in ^resource_uuids, select: {p.uuid, p.title})
    |> repo().all()
    |> Map.new(fn {uuid, title} -> {uuid, %{title: title, path: "/admin/posts/#{uuid}"}} end)
  rescue
    _ -> %{}
  end

  @doc """
  Of `post_uuids`, the posts the person `opts[:user_uuid]` may open: core's
  `PhoenixKit.Mentions` asks this before it tells someone they were
  mentioned in a comment on a post, and before it quotes the comment.

  The post page's own rule: the module on, the `posts` key, then
  `Access.can_view_post?/2` (the author, a published post, or
  `posts.view_all` / `posts.manage_all`). The person's scope is read fresh
  from the database. Nobody, an unknown person, a deactivated account, or the
  module off means none; core treats a raise as none too.
  """
  @spec visible_resource_uuids([String.t()], keyword()) :: [String.t()]
  def visible_resource_uuids(post_uuids, opts) when is_list(post_uuids) do
    post_uuids = Enum.filter(post_uuids, &(is_binary(&1) and UUIDUtils.valid?(&1)))

    with [_ | _] <- post_uuids,
         {:ok, scope} <- viewer_scope(Keyword.get(opts, :user_uuid)),
         true <- enabled?() and Scope.has_module_access?(scope, "posts") do
      from(p in Post,
        where: p.uuid in ^post_uuids,
        select: %{uuid: p.uuid, user_uuid: p.user_uuid, status: p.status}
      )
      |> repo().all()
      |> Enum.filter(&Access.can_view_post?(scope, &1))
      |> Enum.map(& &1.uuid)
    else
      _ -> []
    end
  end

  # Every role the person holds (`narrow: false`): a ping has no session to say
  # which one they act as, and with the role switcher on their default role
  # alone would leave out someone who may open the post after switching.
  defp viewer_scope(user_uuid) when is_binary(user_uuid) do
    with true <- UUIDUtils.valid?(user_uuid),
         %{is_active: true} = user <- Auth.get_user(user_uuid) do
      {:ok, Scope.for_user(user, narrow: false)}
    else
      _ -> :error
    end
  end

  defp viewer_scope(_user_uuid), do: :error

  # ============================================================================
  # Tag Operations
  # ============================================================================

  @doc """
  Finds or creates a tag by name.

  Automatically generates slug from name. Returns existing tag if slug already exists.
  """
  def find_or_create_tag(name) when is_binary(name) do
    changeset = PostTag.changeset(%PostTag{}, %{name: name})

    # A name with nothing to make a slug from ("!!!", "___") leaves the slug
    # nil, and `get_by/2` raises on a nil value: the changeset already says
    # why the name is refused, so it is returned before the lookup.
    case Ecto.Changeset.get_field(changeset, :slug) do
      slug when is_binary(slug) and slug != "" ->
        case repo().get_by(PostTag, slug: slug) do
          nil -> repo().insert(changeset)
          tag -> {:ok, tag}
        end

      _ ->
        {:error, %{changeset | action: :insert}}
    end
  end

  @doc """
  Parses hashtags from text.

  Extracts all hashtags (#word) from text and returns list of tag names.
  A hashtag starts the text or follows whitespace, a comma, an opening
  parenthesis or Markdown emphasis (`**#tag**`), so the `#fragment` of a URL,
  the target of `[text](#anchor)` and the `#Heading` of a `[[Page#Heading]]`
  wiki link are not tags. It may hold letters of any script with their combining marks,
  digits and underscores. An escaped underscore counts as one: the editor
  writes `#привет_мир` as `#привет\\_мир`.
  """
  def parse_hashtags(text) when is_binary(text) do
    # Leaf escapes an underscore unless an ASCII letter or digit stands on
    # both sides of it, hence the `\_` alternative.
    ~r/(?<![^\s,(*~])(?<!\]\()#((?:[\p{L}\p{M}\p{N}_]|\\_)+)/u
    |> Regex.scan(text, capture: :all_but_first)
    |> List.flatten()
    |> Enum.map(&String.replace(&1, "\\_", "_"))
    |> Enum.uniq()
  end

  @doc """
  Adds tags to a post.

  Creates tags if they don't exist, then assigns them to the post.
  Updates usage counters for tags.
  """
  def add_tags_to_post(%Post{uuid: post_uuid}, tag_names) when is_list(tag_names) do
    repo().transaction(fn ->
      tags =
        Enum.map(tag_names, fn name ->
          case find_or_create_tag(name) do
            {:ok, tag} -> tag
            _ -> nil
          end
        end)
        |> Enum.reject(&is_nil/1)

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # Two names can find the same tag ("Elixir" and "elixir" share a slug).
      tags
      |> Enum.uniq_by(& &1.uuid)
      |> Enum.each(fn tag ->
        row = %{post_uuid: post_uuid, tag_uuid: tag.uuid, inserted_at: now, updated_at: now}

        # The count of inserted rows is the only thing that tells a new
        # assignment from one that was already there: the schema has no
        # primary key of its own to come back nil on a conflict.
        case repo().insert_all(PostTagAssignment, [row], on_conflict: :nothing) do
          {1, _} ->
            from(t in PostTag, where: t.uuid == ^tag.uuid)
            |> repo().update_all(inc: [usage_count: 1])

          _ ->
            :ok
        end
      end)

      tags
    end)
  end

  @doc """
  The tag names of `names` that make a tag, one per tag: two names sharing
  a slug ("Elixir", "elixir") are one tag, the first spelling kept. Names
  with nothing to make a slug from ("!!!") are dropped. Order is kept.
  """
  def normalize_tag_names(names) when is_list(names) do
    names
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.map(fn name -> {tag_slug(name), name} end)
    |> Enum.filter(fn {slug, _name} -> is_binary(slug) and slug != "" end)
    |> Enum.uniq_by(fn {slug, _name} -> slug end)
    |> Enum.map(fn {_slug, name} -> name end)
  end

  defp tag_slug(name) do
    %PostTag{}
    |> PostTag.changeset(%{name: name})
    |> Ecto.Changeset.get_field(:slug)
  end

  @doc """
  Makes `tag_names` the post's whole tag set: tags missing from the post are
  added (created when new), tags the post carries that are not in the set
  are removed, and usage counters follow both. An empty list removes every
  tag. Names are normalized first (`normalize_tag_names/1`).

  Returns `{:ok, tags}` with the post's tags afterwards.
  """
  def set_post_tags(%Post{uuid: post_uuid} = post, tag_names) when is_list(tag_names) do
    names = normalize_tag_names(tag_names)

    repo().transaction(fn ->
      {:ok, tags} = add_tags_to_post(post, names)
      keep = MapSet.new(tags, & &1.uuid)

      from(ta in PostTagAssignment, where: ta.post_uuid == ^post_uuid, select: ta.tag_uuid)
      |> repo().all()
      |> Enum.reject(&MapSet.member?(keep, &1))
      |> Enum.each(&remove_tag_from_post(post_uuid, &1))

      tags
    end)
  end

  @doc """
  Removes a tag from a post.
  """
  def remove_tag_from_post(post_uuid, tag_uuid) do
    case repo().get_by(PostTagAssignment, post_uuid: post_uuid, tag_uuid: tag_uuid) do
      nil ->
        {:error, :not_found}

      assignment ->
        repo().transaction(fn ->
          repo().delete(assignment)

          # Decrement tag usage
          from(t in PostTag, where: t.uuid == ^tag_uuid and t.usage_count > 0)
          |> repo().update_all(inc: [usage_count: -1])

          assignment
        end)
    end
  end

  @doc """
  Lists popular tags by usage count.
  """
  def list_popular_tags(limit \\ 20) do
    from(t in PostTag, order_by: [desc: t.usage_count], limit: ^limit)
    |> repo().all()
  end

  @doc """
  Lists the tags carried by at least one post, ordered by name. With
  `visible_to:` (as in `list_posts/1`) only posts that viewer may see
  count, so a tag used only on someone else's draft is not listed.

  `limit:` keeps the most used tags (by `usage_count`), still returned by
  name; `uuids:` restricts the list to those tags (values that are not a
  uuid are ignored).
  """
  def list_tags(opts \\ []) do
    tagged =
      from(p in Post,
        join: ta in PostTagAssignment,
        on: ta.post_uuid == p.uuid,
        select: ta.tag_uuid
      )
      |> maybe_filter_visible_to(Keyword.get(opts, :visible_to, :all))

    from(t in PostTag,
      where: t.uuid in subquery(tagged),
      order_by: [desc: t.usage_count, asc: t.name]
    )
    |> maybe_only_tags(Keyword.get(opts, :uuids))
    |> maybe_limit(Keyword.get(opts, :limit))
    |> repo().all()
    |> Enum.sort_by(& &1.name)
  end

  defp maybe_only_tags(query, uuids) when is_list(uuids) do
    valid = for uuid <- uuids, {:ok, cast} <- [Ecto.UUID.cast(uuid)], do: cast
    where(query, [t], t.uuid in ^valid)
  end

  defp maybe_only_tags(query, _uuids), do: query

  # ============================================================================
  # Group Operations
  # ============================================================================

  @doc """
  Creates a user group.
  """
  def create_group(user_uuid, attrs) when is_binary(user_uuid) do
    create_group_with_uuid(user_uuid, attrs)
  end

  defp create_group_with_uuid(user_uuid, attrs) do
    case Auth.get_user(user_uuid) do
      %{uuid: uuid} ->
        attrs = put_owner(attrs, uuid)

        %PostGroup{}
        |> PostGroup.changeset(attrs)
        |> repo().insert()

      nil ->
        {:error, :user_not_found}
    end
  end

  @doc """
  Updates a group and logs `group.updated`.

  The actor is the `:actor_uuid` option when the caller passes one (the
  admin LiveViews pass `PhoenixKitWeb.Actor.opts/1`), else the group's owner,
  so a `posts.manage_all` holder renaming someone else's board, or turning it
  public, is named in the feed.
  """
  def update_group(%PostGroup{} = group, attrs, opts \\ []) do
    result =
      group
      |> PostGroup.changeset(attrs)
      |> repo().update()

    with {:ok, updated} <- result do
      PhoenixKit.Activity.log(
        "posts",
        "group.updated",
        actor_opts(group, opts) ++
          [
            mode: "auto",
            resource_type: "post_group",
            resource_uuid: updated.uuid,
            metadata: %{"actor_role" => "user", "name" => updated.name}
          ]
      )
    end

    result
  end

  @doc """
  Deletes a group and logs `group.deleted`. The posts in it are not deleted.

  The actor is the `:actor_uuid` option when the caller passes one (the
  admin LiveViews pass `PhoenixKitWeb.Actor.opts/1`), else the group's owner,
  so a `posts.manage_all` holder deleting someone else's board is named in
  the feed.
  """
  def delete_group(%PostGroup{} = group, opts \\ []) do
    result = repo().delete(group)

    with {:ok, deleted} <- result do
      PhoenixKit.Activity.log(
        "posts",
        "group.deleted",
        actor_opts(group, opts) ++
          [
            mode: "auto",
            resource_type: "post_group",
            resource_uuid: deleted.uuid,
            metadata: %{"actor_role" => "user", "name" => deleted.name}
          ]
      )
    end

    result
  end

  @doc """
  Gets a single group by ID with optional preloads.

  Returns `nil` if group not found.
  """
  def get_group(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    case repo().get(PostGroup, id) do
      nil -> nil
      group -> repo().preload(group, preloads)
    end
  end

  @doc """
  Gets a single group by ID with optional preloads.

  Raises `Ecto.NoResultsError` if group not found.
  """
  def get_group!(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    PostGroup
    |> repo().get!(id)
    |> repo().preload(preloads)
  end

  @doc """
  Adds a post to a group.
  """
  def add_post_to_group(post_uuid, group_uuid, opts \\ []) do
    position = Keyword.get(opts, :position, 0)

    repo().transaction(fn ->
      case %PostGroupAssignment{}
           |> PostGroupAssignment.changeset(%{
             post_uuid: post_uuid,
             group_uuid: group_uuid,
             position: position
           })
           |> repo().insert() do
        {:ok, assignment} ->
          from(g in PostGroup, where: g.uuid == ^group_uuid)
          |> repo().update_all(inc: [post_count: 1])

          assignment

        {:error, changeset} ->
          repo().rollback(changeset)
      end
    end)
  end

  @doc """
  Adds multiple posts to a group in a single transaction.
  """
  def add_posts_to_group(post_uuids, group_uuid, opts \\ []) do
    position = Keyword.get(opts, :position, 0)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    entries =
      Enum.map(post_uuids, fn post_uuid ->
        %{
          post_uuid: post_uuid,
          group_uuid: group_uuid,
          position: position,
          inserted_at: now,
          updated_at: now
        }
      end)

    repo().transaction(fn ->
      {inserted_count, _} =
        repo().insert_all(PostGroupAssignment, entries, on_conflict: :nothing)

      if inserted_count > 0 do
        from(g in PostGroup, where: g.uuid == ^group_uuid)
        |> repo().update_all(inc: [post_count: inserted_count])
      end

      inserted_count
    end)
  end

  @doc """
  Removes a post from a group.
  """
  def remove_post_from_group(post_uuid, group_uuid) do
    case repo().get_by(PostGroupAssignment, post_uuid: post_uuid, group_uuid: group_uuid) do
      nil ->
        {:error, :not_found}

      assignment ->
        repo().transaction(fn ->
          repo().delete(assignment)

          from(g in PostGroup, where: g.uuid == ^group_uuid and g.post_count > 0)
          |> repo().update_all(inc: [post_count: -1])

          assignment
        end)
    end
  end

  @doc """
  Lists user's groups.

  Options: `:search` (text in the name or the description; blank means no
  search), `:limit` (a positive integer; no limit when absent) and `:preload`.
  """
  def list_user_groups(user_uuid, opts \\ [])

  def list_user_groups(user_uuid, opts) when is_binary(user_uuid) do
    list_user_groups_by_uuid(user_uuid, opts)
  end

  defp list_user_groups_by_uuid(user_uuid, opts) do
    preloads = Keyword.get(opts, :preload, [])

    from(g in PostGroup, where: g.user_uuid == ^user_uuid, order_by: [asc: g.position])
    |> maybe_search_groups(Keyword.get(opts, :search))
    |> maybe_limit(Keyword.get(opts, :limit))
    |> repo().all()
    |> repo().preload(preloads)
  end

  @doc """
  Lists groups ordered by name: every group, or with `visible_to: user_uuid`
  only that user's own groups and public ones (`is_public`). A nil uuid keeps
  public groups only. Also takes `:search` (as `list_user_groups/2`),
  `:limit` (a positive integer; no limit when absent) and `:preload`.
  """
  def list_groups(opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    from(g in PostGroup, order_by: [asc: g.name, asc: g.uuid])
    |> maybe_groups_visible_to(Keyword.get(opts, :visible_to, :all))
    |> maybe_search_groups(Keyword.get(opts, :search))
    |> maybe_limit(Keyword.get(opts, :limit))
    |> repo().all()
    |> repo().preload(preloads)
  end

  @doc """
  Counts the posts in each of `group_uuids`, as `%{group_uuid => count}`
  (a group with none is absent). With `visible_to:` (as in `list_posts/1`)
  only the posts that viewer may see are counted.
  """
  def count_posts_by_group(group_uuids, opts \\ []) when is_list(group_uuids) do
    from(p in Post,
      join: ga in PostGroupAssignment,
      on: ga.post_uuid == p.uuid,
      where: ga.group_uuid in ^group_uuids,
      group_by: ga.group_uuid,
      select: {ga.group_uuid, count(p.uuid)}
    )
    |> maybe_filter_visible_to(Keyword.get(opts, :visible_to, :all))
    |> repo().all()
    |> Map.new()
  end

  @doc """
  Lists posts in a group.
  """
  def list_posts_by_group(group_uuid, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    from(p in Post,
      join: ga in PostGroupAssignment,
      on: ga.post_uuid == p.uuid,
      where: ga.group_uuid == ^group_uuid,
      order_by: [asc: ga.position]
    )
    |> repo().all()
    |> repo().preload(preloads)
  end

  @doc """
  Reorders user's groups.
  """
  def reorder_groups(user_uuid, group_uuid_positions) when is_map(group_uuid_positions) do
    case repo().transaction(fn ->
           Enum.each(group_uuid_positions, fn {group_uuid, position} ->
             from(g in PostGroup, where: g.uuid == ^group_uuid and g.user_uuid == ^user_uuid)
             |> repo().update_all(set: [position: position])
           end)
         end) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # ============================================================================
  # Mention Operations
  # ============================================================================

  @doc """
  Adds a mention to a post.
  """
  def add_mention_to_post(post_uuid, user_uuid, mention_type \\ "mention")

  def add_mention_to_post(post_uuid, user_uuid, mention_type) when is_binary(user_uuid) do
    if UUIDUtils.valid?(user_uuid) do
      %PostMention{}
      |> PostMention.changeset(%{
        post_uuid: post_uuid,
        user_uuid: user_uuid,
        mention_type: mention_type
      })
      |> repo().insert()
    else
      {:error, :invalid_user_uuid}
    end
  end

  @doc """
  Removes a mention from a post.
  """
  def remove_mention_from_post(post_uuid, user_uuid) when is_binary(user_uuid) do
    if UUIDUtils.valid?(user_uuid) do
      do_remove_mention(post_uuid, user_uuid)
    else
      {:error, :invalid_user_uuid}
    end
  end

  defp do_remove_mention(post_uuid, user_uuid) do
    case repo().get_by(PostMention, post_uuid: post_uuid, user_uuid: user_uuid) do
      nil -> {:error, :not_found}
      mention -> repo().delete(mention)
    end
  end

  @doc """
  Lists mentioned users in a post.
  """
  def list_post_mentions(post_uuid, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    from(m in PostMention, where: m.post_uuid == ^post_uuid)
    |> repo().all()
    |> repo().preload(preloads)
  end

  # ============================================================================
  # Media Operations
  # ============================================================================

  @doc """
  Attaches media to a post.
  """
  def attach_media(post_uuid, file_uuid, opts \\ []) do
    position = Keyword.get(opts, :position, 1)
    caption = Keyword.get(opts, :caption)

    %PostMedia{}
    |> PostMedia.changeset(%{
      post_uuid: post_uuid,
      file_uuid: file_uuid,
      position: position,
      caption: caption
    })
    |> repo().insert()
  end

  @doc """
  Detaches media from a post.
  """
  def detach_media(post_uuid, file_uuid) do
    case repo().get_by(PostMedia, post_uuid: post_uuid, file_uuid: file_uuid) do
      nil -> {:error, :not_found}
      media -> repo().delete(media)
    end
  end

  @doc """
  Detaches media from a post by PostMedia ID.
  """
  def detach_media_by_uuid(media_uuid) do
    case repo().get(PostMedia, media_uuid) do
      nil -> {:error, :not_found}
      media -> repo().delete(media)
    end
  end

  @doc """
  Lists media for a post (ordered by position).
  """
  def list_post_media(post_uuid, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [:file])

    from(m in PostMedia, where: m.post_uuid == ^post_uuid, order_by: [asc: m.position])
    |> repo().all()
    |> repo().preload(preloads)
  end

  @doc """
  Reorders media in a post.
  """
  def reorder_media(post_uuid, file_uuid_positions) when is_map(file_uuid_positions) do
    case repo().transaction(fn ->
           # Two-pass approach to avoid unique constraint violations on (post_id, position)
           # Pass 1: Set all positions to negative values (temporary)
           Enum.each(file_uuid_positions, fn {file_uuid, position} ->
             from(m in PostMedia, where: m.post_uuid == ^post_uuid and m.file_uuid == ^file_uuid)
             |> repo().update_all(set: [position: -position])
           end)

           # Pass 2: Set the correct positive positions
           Enum.each(file_uuid_positions, fn {file_uuid, position} ->
             from(m in PostMedia, where: m.post_uuid == ^post_uuid and m.file_uuid == ^file_uuid)
             |> repo().update_all(set: [position: position])
           end)
         end) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Sets the featured image for a post (PostMedia with position 1).
  """
  def set_featured_image(post_uuid, file_uuid) do
    repo().transaction(fn ->
      # Remove existing featured image if present
      from(m in PostMedia, where: m.post_uuid == ^post_uuid and m.position == 1)
      |> repo().delete_all()

      # Insert new featured image at position 1
      case %PostMedia{}
           |> PostMedia.changeset(%{
             post_uuid: post_uuid,
             file_uuid: file_uuid,
             position: 1
           })
           |> repo().insert() do
        {:ok, media} -> media
        {:error, changeset} -> repo().rollback(changeset)
      end
    end)
  end

  @doc """
  Gets the featured image for a post (PostMedia with position 1).
  """
  def get_featured_image(post_uuid) do
    from(m in PostMedia,
      where: m.post_uuid == ^post_uuid and m.position == 1,
      preload: [:file]
    )
    |> repo().one()
  end

  @doc """
  Removes the featured image from a post.
  """
  def remove_featured_image(post_uuid) do
    {count, _} =
      from(m in PostMedia, where: m.post_uuid == ^post_uuid and m.position == 1)
      |> repo().delete_all()

    {:ok, count}
  end

  # ============================================================================
  # Private Helper Functions
  # ============================================================================

  defp maybe_filter_by_user(query, nil), do: query

  defp maybe_filter_by_user(query, user_uuid) when is_binary(user_uuid) do
    where(query, [p], p.user_uuid == ^user_uuid)
  end

  defp maybe_groups_visible_to(query, :all), do: query
  defp maybe_groups_visible_to(query, nil), do: where(query, [g], g.is_public == true)

  defp maybe_groups_visible_to(query, user_uuid) when is_binary(user_uuid) do
    where(query, [g], g.user_uuid == ^user_uuid or g.is_public == true)
  end

  # `:all` (the option absent) leaves the query alone. A nil uuid (no
  # signed-in user) keeps only published posts, never everything.
  defp maybe_filter_visible_to(query, :all), do: query

  defp maybe_filter_visible_to(query, nil) do
    published = PhoenixKitPosts.Access.published_statuses()
    where(query, [p], p.status in ^published)
  end

  defp maybe_filter_visible_to(query, user_uuid) when is_binary(user_uuid) do
    published = PhoenixKitPosts.Access.published_statuses()
    where(query, [p], p.user_uuid == ^user_uuid or p.status in ^published)
  end

  defp maybe_filter_by_status(query, nil), do: query

  defp maybe_filter_by_status(query, status) do
    where(query, [p], p.status == ^status)
  end

  defp maybe_filter_by_type(query, nil), do: query

  defp maybe_filter_by_type(query, type) do
    where(query, [p], p.type == ^type)
  end

  defp maybe_filter_by_group(query, nil), do: query

  # A subquery, not a join: `maybe_search/2` and the other filters bind the
  # post positionally, and a join would also need a `distinct` for the count.
  defp maybe_filter_by_group(query, group_uuid) do
    in_group =
      from(ga in PostGroupAssignment, where: ga.group_uuid == ^group_uuid, select: ga.post_uuid)

    where(query, [p], p.uuid in subquery(in_group))
  end

  defp maybe_filter_by_tag(query, nil), do: query

  # A subquery, as for the group filter.
  defp maybe_filter_by_tag(query, tag_uuid) do
    tagged =
      from(ta in PostTagAssignment, where: ta.tag_uuid == ^tag_uuid, select: ta.post_uuid)

    where(query, [p], p.uuid in subquery(tagged))
  end

  defp maybe_search(query, nil), do: query

  defp maybe_search(query, search_term) do
    search_pattern = "%#{search_term}%"

    where(
      query,
      [p],
      ilike(p.title, ^search_pattern) or ilike(p.content, ^search_pattern)
    )
  end

  defp maybe_search_groups(query, nil), do: query

  defp maybe_search_groups(query, search_term) do
    case String.trim(search_term) do
      "" ->
        query

      term ->
        search_pattern = "%#{term}%"

        where(
          query,
          [g],
          ilike(g.name, ^search_pattern) or ilike(g.description, ^search_pattern)
        )
    end
  end

  defp maybe_limit(query, limit) when is_integer(limit) and limit > 0, do: limit(query, ^limit)
  defp maybe_limit(query, _limit), do: query

  # Forms send string keys, code calls with atoms, and `cast/3` raises on a map
  # that mixes the two — so the keys become strings before the owner joins them.
  defp put_owner(attrs, user_uuid) do
    attrs
    |> Map.new(fn {key, value} -> {to_string(key), value} end)
    |> Map.put("user_uuid", user_uuid)
  end

  defp maybe_paginate(query, nil, _per_page), do: query
  defp maybe_paginate(query, _page, nil), do: query

  defp maybe_paginate(query, page, per_page) when is_integer(page) and is_integer(per_page) do
    offset = (page - 1) * per_page

    query
    |> limit(^per_page)
    |> offset(^offset)
  end

  # Records a deep-linkable post action in PhoenixKit's activity feed. The entry
  # carries `resource_type: "post"` + the post uuid, so the feed resolves it to
  # the post's page via `resolve_comment_resources/1`. Core's log never raises,
  # so a logging failure never breaks the underlying post operation.
  defp log_post_activity(action, post_uuid, title, actor_opts) do
    metadata =
      if title,
        do: %{"actor_role" => "user", "title" => title},
        else: %{"actor_role" => "user"}

    PhoenixKit.Activity.log(
      "posts",
      action,
      actor_opts ++
        [mode: "auto", resource_type: "post", resource_uuid: post_uuid, metadata: metadata]
    )

    :ok
  end

  # Actor for owner-context actions (publish/delete, a post or a group): an
  # explicit `:actor_uuid` from the caller, else the post's author or the
  # group's owner. `PhoenixKitWeb.Actor.opts/1` also
  # says who is really behind the session — acting for an organization, or signed
  # in as this user — and those travel with it, or the feed would put an
  # administrator's delete in the name of the user they signed in as.
  defp actor_opts(%{user_uuid: owner}, opts) do
    opts
    |> Keyword.take([:actor_uuid, :acting_user_uuid, :impersonated_by_uuid])
    |> Keyword.put_new(:actor_uuid, owner)
  end

  # Get repository based on configuration (for tests and apps with custom repos)
  defp repo do
    PhoenixKit.RepoHelper.repo()
  end
end
