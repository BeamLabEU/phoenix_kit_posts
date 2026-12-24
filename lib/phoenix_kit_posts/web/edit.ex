defmodule PhoenixKitPosts.Web.Edit do
  @moduledoc """
  LiveView for creating and editing posts.

  Provides a comprehensive post editor with:
  - Basic post fields (title, subtitle, content, type, status)
  - Tag and mention management
  - Group assignment
  - Scheduled publishing
  - SEO slug generation

  ## Route

  - New post: `{prefix}/admin/posts/new`
  - Edit post: `{prefix}/admin/posts/:id/edit`

  Note: `{prefix}` is your configured PhoenixKit URL prefix (default: `/phoenix_kit`).
  """

  use PhoenixKitWeb, :live_view
  # Rebind gettext macros to the posts module's own catalogs (priv/gettext).
  # Must stay directly under the `use PhoenixKitWeb` line: the backend is
  # resolved at each call site's expansion, so a gettext/1 written above
  # this line would still bind to core's backend.
  use Gettext, backend: PhoenixKitPosts.Gettext

  alias Phoenix.Component

  import Leaf, only: [leaf_editor: 1]
  alias PhoenixKit.Modules.Storage.URLSigner
  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes
  alias PhoenixKit.Utils.Slug
  alias PhoenixKitPosts.Access
  alias PhoenixKitPosts.Post
  alias PhoenixKitPosts.Web.Dates
  alias PhoenixKitPosts.Web.ScheduleInput

  # The modes Leaf's `:mode` attr accepts, and the one Leaf itself defaults
  # to. Anything outside this list must never reach Leaf — its internal
  # normalize_mode/2 has no catch-all clause.
  @leaf_editor_modes [:visual, :hybrid, :markdown, :html]
  @default_editor_mode :hybrid

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      # Trail: Admin Panel / Posts / New post, or / Posts / <post> / Edit;
      # title and crumbs land in handle_params.
      |> assign(:page_title, gettext("Post"))
      |> assign(:page_section, gettext("Posts"))
      |> assign(:page_section_path, Routes.path("/admin/posts"))
      |> assign(:page_crumbs, [])
      |> assign(:project_title, Settings.get_project_title())
      |> assign(:current_user, socket.assigns[:phoenix_kit_current_user])
      |> assign(:post, nil)
      |> assign(:form, nil)
      |> assign(:content, "")

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"id" => post_uuid}, _uri, socket) do
    current_user = socket.assigns.current_user

    case PhoenixKitPosts.get_post(post_uuid, preload: [:user, :media, :tags, :groups, :mentions]) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Post not found"))
         |> push_navigate(to: Routes.path("/admin/posts"))}

      post ->
        # The author, or a `posts.manage_all` holder — the same rule every
        # other page applies (PhoenixKitPosts.Access).
        if Access.can_manage_post?(socket.assigns[:phoenix_kit_current_scope], post) do
          form_data = %{
            "title" => post.title || "",
            "sub_title" => post.sub_title || "",
            "type" => post.type || "post",
            "status" => post.status || "draft",
            "slug" => post.slug || "",
            "scheduled_at" => ScheduleInput.to_input(post.scheduled_at, current_user)
          }

          {:noreply,
           socket
           |> assign_edit_titles(post)
           |> assign(:post, post)
           |> assign(:form, Component.to_form(form_data, as: :post))
           |> assign(:content, post.content || "")
           |> load_form_data()}
        else
          {:noreply,
           socket
           |> put_flash(:error, gettext("You don't have permission to edit this post"))
           |> push_navigate(to: Routes.path("/admin/posts"))}
        end
    end
  end

  # `?title=` prefills the title: a Ctrl/Cmd-click on a wiki link to a post
  # that does not exist yet lands here (see `handle_info/2` for
  # `:leaf_link_clicked`).
  def handle_params(params, _uri, socket) do
    current_user = socket.assigns.current_user

    form_data = %{
      "title" => prefill_title(params),
      "sub_title" => "",
      "type" => "post",
      "status" => Settings.get_setting("posts_default_status", "draft"),
      "slug" => ""
    }

    {:noreply,
     socket
     |> assign(:page_title, gettext("New post"))
     |> assign(:page_crumbs, [])
     |> assign(:post, %{uuid: nil, user_uuid: current_user.uuid})
     |> assign(:form, Component.to_form(form_data, as: :post))
     |> assign(:content, "")
     |> load_form_data()}
  end

  # An edit page names the post: the header shows its title, linked to the
  # post's own page; the browser tab reads "Edit <title>"; the trail stops at
  # the list. A save leaves the page, so the title cannot go stale here.
  defp assign_edit_titles(socket, post) do
    name =
      case post.title && String.trim(post.title) do
        blank when blank in [nil, ""] -> gettext("Untitled")
        _ -> post.title
      end

    socket
    |> assign(:page_title, gettext("Edit %{name}", name: name))
    |> assign(:page_heading, name)
    |> assign(:page_heading_path, Routes.path("/admin/posts/#{post.uuid}"))
    |> assign(:page_crumbs, [])
  end

  @impl true
  def handle_event("validate", %{"post" => post_params}, socket) do
    form = Component.to_form(post_params, as: :post)
    {:noreply, assign(socket, :form, form)}
  end

  @impl true
  def handle_event("save", %{"post" => post_params}, socket) do
    # Merge content from assigns (stored separately from form)
    content = socket.assigns[:live_content] || socket.assigns.content
    # The author is the server's to say: `Post.changeset/2` casts `user_uuid`,
    # so a crafted save could otherwise put the post in someone else's name.
    post_params = post_params |> Map.delete("user_uuid") |> Map.put("content", content)

    # Parse tags from content if auto-tagging is enabled
    tags = PhoenixKitPosts.parse_hashtags(content)

    # Generate slug if auto-slug is enabled and slug is empty
    post_params = maybe_generate_slug(post_params)

    # Get post_uuid - handle both struct and map cases
    post_uuid = Map.get(socket.assigns.post, :uuid)

    # Re-checked here and not only when the form loaded: every write event
    # re-checks (PhoenixKitPosts.Access), so a socket holding a post this
    # user may not change cannot save it. A new post (no uuid) is created in
    # the server's name regardless.
    if post_uuid &&
         !Access.can_manage_post?(
           socket.assigns[:phoenix_kit_current_scope],
           socket.assigns.post
         ) do
      {:noreply,
       put_flash(socket, :error, gettext("You don't have permission to edit this post"))}
    else
      save_post(socket, post_uuid, post_params, tags)
    end
  end

  @impl true
  def handle_event("cancel", _params, socket) do
    {:noreply, push_navigate(socket, to: Routes.path("/admin/posts"))}
  end

  @impl true
  def handle_event("add_tag", %{"value" => tag_name}, socket) do
    tag_name = String.trim(tag_name)

    if tag_name != "" do
      current_tags = socket.assigns.selected_tags
      max_tags = String.to_integer(Settings.get_setting("posts_max_tags", "20"))

      if length(current_tags) < max_tags and tag_name not in current_tags do
        {:noreply, assign(socket, :selected_tags, [tag_name | current_tags])}
      else
        {:noreply, socket}
      end
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("remove_tag", %{"tag" => tag_name}, socket) do
    current_tags = Enum.reject(socket.assigns.selected_tags, &(&1 == tag_name))
    {:noreply, assign(socket, :selected_tags, current_tags)}
  end

  # Post-image picker / remove / drag-reorder are delegated to
  # PhoenixKitWeb.Components.MediaGallery (see edit.html.heex). The gallery
  # owns its embedded picker + SortableGrid; we react to the single
  # `{MediaGallery, "post-images-gallery", {:changed, uuids}}` message it
  # emits (handle_info clause below) and sync the new ordering to post_media
  # DB rows (existing post) or the in-memory pending list (unsaved post).

  # Handle content changes from MarkdownEditor/Leaf component
  @impl true
  def handle_info(
        {:editor_content_changed, %{content: content, editor_id: "post-content-editor" <> _}},
        socket
      ) do
    {:noreply, assign(socket, :live_content, content)}
  end

  # Handle image/video insert from MarkdownEditor toolbar
  def handle_info({:editor_insert_component, %{type: type}}, socket)
      when type in [:image, :video] do
    do_insert_component(socket, type)
  end

  # Media selection from the Leaf editor's MediaSelectorModal. Post-image
  # selection no longer routes through here — MediaGallery owns that picker
  # and reports via `{:changed, …}`. This handles only content image/video
  # insertion into the post body.
  def handle_info({:media_selected, file_uuids}, socket) do
    socket =
      if not Enum.empty?(file_uuids) && socket.assigns.inserting_media_type do
        # Content image insertion (supports multiple files)
        media_type = socket.assigns.inserting_media_type

        # Build structured media list for client-side insertion
        media_items =
          Enum.map(file_uuids, fn fid ->
            %{url: get_file_url(fid), type: media_type}
          end)

        socket
        |> assign(:show_media_selector, false)
        |> assign(:inserting_media_type, nil)
        |> push_event("insert-media", %{items: media_items})
      else
        assign(socket, :show_media_selector, false)
      end

    {:noreply, socket}
  end

  # Handle media selector modal closed
  def handle_info({:media_selector_closed}, socket) do
    {:noreply,
     socket
     |> assign(:show_media_selector, false)
     |> assign(:inserting_media_type, nil)}
  end

  # MediaGallery (post images) emits this when the user picks / removes /
  # reorders. Diff against the current `post_images` and apply to either the
  # DB (existing post) or the in-memory pending list (new post, where
  # `pending_image_uuids` is consumed in the save path).
  def handle_info(
        {PhoenixKitWeb.Components.MediaGallery, "post-images-gallery", {:changed, new_uuids}},
        socket
      ) do
    post_uuid = Map.get(socket.assigns.post, :uuid)
    current_images = socket.assigns[:post_images] || []
    current_uuids = Enum.map(current_images, &to_string(&1.file_uuid))

    added = new_uuids -- current_uuids
    removed = current_uuids -- new_uuids

    if post_uuid do
      # Existing post — apply diff to DB rows, then reload. `removed`/`added`
      # carry *file* uuids, so detach via (post_uuid, file_uuid) — not
      # detach_media_by_uuid/1, which looks up by the PostMedia primary key.
      Enum.each(removed, &PhoenixKitPosts.detach_media(post_uuid, &1))

      max_position =
        Enum.reduce(current_images, 0, fn img, acc -> max(acc, img.position) end)

      added
      |> Enum.with_index(max_position + 1)
      |> Enum.each(fn {file_uuid, position} ->
        PhoenixKitPosts.attach_media(post_uuid, file_uuid, position: position)
      end)

      # Renumber to a contiguous 1..n matching the gallery's order whenever the
      # selection changed. Keeps `position == 1` pointing at the featured image
      # (see get_featured_image/1) even after removals, and applies reorders.
      if new_uuids != current_uuids do
        positions =
          new_uuids
          |> Enum.with_index(1)
          |> Map.new(fn {file_uuid, position} -> {file_uuid, position} end)

        PhoenixKitPosts.reorder_media(post_uuid, positions)
      end

      post_images = PhoenixKitPosts.list_post_media(post_uuid, preload: [:file])
      {:noreply, assign(socket, :post_images, post_images)}
    else
      # New post — sync in-memory list + pending_image_uuids (consumed in
      # the save path when the post is created).
      new_images =
        new_uuids
        |> Enum.with_index(1)
        |> Enum.map(fn {file_uuid, position} ->
          case Enum.find(current_images, &(to_string(&1.file_uuid) == file_uuid)) do
            nil -> %{file_uuid: file_uuid, file: nil, position: position, id: nil}
            existing -> %{existing | position: position}
          end
        end)

      {:noreply,
       socket
       |> assign(:post_images, new_images)
       |> assign(:pending_image_uuids, new_uuids)}
    end
  end

  # Handle Leaf editor messages
  @impl true
  def handle_info({:leaf_changed, %{markdown: content}}, socket) do
    {:noreply, assign(socket, :live_content, content)}
  end

  # Leaf found `[[…]]` targets it has no answer for. Only the host knows what
  # exists, so resolve them against the posts here and reply. A post the
  # editor may not see answers as missing, so a link never reveals it. `seq`
  # is echoed back so Leaf can drop an answer a later keystroke superseded.
  @impl true
  def handle_info({:leaf_resolve_links, %{editor_id: id, targets: targets, seq: seq}}, socket) do
    resolved =
      targets
      |> PhoenixKitPosts.resolve_wiki_targets(wiki_link_opts(socket))
      |> Map.new(fn {target, post} -> {target, wiki_link_target(post)} end)

    send_update(Leaf, id: id, action: :link_targets, seq: seq, targets: resolved)

    {:noreply, socket}
  end

  # A wiki link was Ctrl/Cmd-clicked (`follow: :modifier` in the template; a
  # bare click edits the link). An existing post opens in a NEW TAB, a missing
  # one opens the new-post form there with the title prefilled — never this
  # tab, which would throw away whatever has not been saved yet. The target is
  # resolved again here: the `href` in the payload comes from the browser.
  @impl true
  def handle_info({:leaf_link_clicked, %{target: target}}, socket) when is_binary(target) do
    # Clamped to the title column — the new-post form clamps the same way when
    # it prefills — so the pushed event never carries the raw client target.
    name =
      target
      |> PhoenixKitPosts.wiki_target_name()
      |> String.slice(0, Post.column_widths().title)

    if name == "" do
      {:noreply, socket}
    else
      url =
        case PhoenixKitPosts.resolve_wiki_targets([target], wiki_link_opts(socket)) do
          %{^target => %Post{uuid: uuid}} ->
            Routes.path("/admin/posts/#{uuid}")

          _ ->
            Routes.path("/admin/posts/new?" <> URI.encode_query(%{"title" => name}))
        end

      {:noreply, push_event(socket, "phoenix-kit-posts:open-url", %{url: url})}
    end
  end

  @impl true
  def handle_info({:leaf_insert_request, %{type: type}}, socket) do
    do_insert_component(socket, type)
  end

  @impl true
  def handle_info({:leaf_mode_changed, _}, socket), do: {:noreply, socket}

  # Catch-all for other editor events
  def handle_info({:editor_insert_component, _}, socket), do: {:noreply, socket}
  def handle_info({:editor_save_requested, _}, socket), do: {:noreply, socket}

  # Catch-all for the editor's remaining notifications. Leaf sends more than
  # the clauses above (`{:leaf_suggest, …}`, `{:leaf_focus, …}`, … — its
  # moduledoc lists them; every one is a `{tag, payload}` pair) and the
  # dependency has an open ceiling. A guard cannot test an atom's prefix, so
  # this ignores any `{atom, payload}` pair rather than only `{:leaf_…, …}`:
  # dropping a stray message beats crashing the editor and losing unsaved
  # work. A specific clause must therefore sit ABOVE this one to be reached.
  def handle_info({msg, _payload}, socket) when is_atom(msg), do: {:noreply, socket}

  defp prefill_title(%{"title" => title}) when is_binary(title) do
    title |> String.trim() |> String.slice(0, Post.column_widths().title)
  end

  defp prefill_title(_params), do: ""

  # Only posts this editor may see resolve (PhoenixKitPosts.Access).
  defp wiki_link_opts(socket), do: Access.list_opts(socket.assigns[:phoenix_kit_current_scope])

  # The reply shape Leaf expects: `%{href, exists, title}`, `title` being the
  # link's tooltip. Leaf ships no wording of its own for a missing target.
  defp wiki_link_target(%Post{uuid: uuid, title: title}) do
    %{href: Routes.path("/admin/posts/#{uuid}"), exists: true, title: title}
  end

  defp wiki_link_target(nil) do
    %{
      href: nil,
      exists: false,
      title: gettext("No post with this title yet. Ctrl/Cmd-click to start one.")
    }
  end

  defp do_insert_component(socket, type) when type in [:image, :video] do
    {:noreply,
     socket
     |> assign(:show_media_selector, true)
     |> assign(:inserting_media_type, type)
     |> assign(:media_selector_mode, :multiple)}
  end

  defp do_insert_component(socket, _type), do: {:noreply, socket}

  ## --- Private Helper Functions ---

  # Get a URL for a file from storage (for standard markdown image syntax)
  defp get_file_url(file_uuid) do
    # Use "original" variant for the full-size image
    URLSigner.signed_url(file_uuid, "original")
  end

  defp save_post(socket, nil, post_params, tags) do
    # Convert scheduled_at from user's local time to UTC
    post_params = convert_scheduled_at_to_utc(post_params, socket.assigns.current_user)
    new_status = post_params["status"]

    # Creating new post
    # First create with draft status if scheduling, then schedule separately
    create_params =
      if new_status == "scheduled" do
        Map.put(post_params, "status", "draft")
      else
        post_params
      end

    try do
      case PhoenixKitPosts.create_post(socket.assigns.current_user.uuid, create_params) do
        {:ok, post} ->
          # If scheduling, create the scheduled job
          post =
            if new_status == "scheduled" and post_params["scheduled_at"] do
              case PhoenixKitPosts.schedule_post(post, post_params["scheduled_at"]) do
                {:ok, scheduled_post} -> scheduled_post
                {:error, _reason} -> post
              end
            else
              post
            end

          # Handle tags
          if tags != [] do
            PhoenixKitPosts.add_tags_to_post(post, tags)
          end

          # Handle pending images (set during new post creation)
          pending_ids = socket.assigns[:pending_image_uuids] || []

          pending_ids
          |> Enum.with_index(1)
          |> Enum.each(fn {file_uuid, position} ->
            PhoenixKitPosts.attach_media(post.uuid, file_uuid, position: position)
          end)

          {:noreply,
           socket
           |> put_flash(:info, gettext("Post created successfully"))
           |> push_navigate(to: Routes.path("/admin/posts/#{post.uuid}"))}

        {:error, _changeset} ->
          {:noreply,
           socket
           |> put_flash(:error, gettext("Failed to create post"))
           |> assign(:form, Component.to_form(post_params, as: :post))}
      end
    rescue
      e ->
        require Logger
        Logger.error("Post save failed: #{Exception.message(e)}")
        {:noreply, put_flash(socket, :error, gettext("Something went wrong. Please try again."))}
    end
  end

  defp save_post(socket, _post_uuid, post_params, tags) do
    # Convert scheduled_at from user's local time to UTC
    post_params = convert_scheduled_at_to_utc(post_params, socket.assigns.current_user)
    post = socket.assigns.post
    new_status = post_params["status"]
    old_status = post.status

    result =
      cond do
        # Scheduling a post (new status is "scheduled" with a datetime)
        new_status == "scheduled" and post_params["scheduled_at"] ->
          scheduled_at = post_params["scheduled_at"]

          # Pass all other params to schedule_post (it will set status and scheduled_at)
          other_params =
            post_params
            |> Map.delete("scheduled_at")
            |> Map.delete("status")

          PhoenixKitPosts.schedule_post(post, scheduled_at, other_params)

        # Unscheduling a post (was scheduled, now something else)
        old_status == "scheduled" and new_status != "scheduled" ->
          case PhoenixKitPosts.unschedule_post(post) do
            {:ok, unscheduled_post} ->
              # Apply the new status/other changes
              PhoenixKitPosts.update_post(unscheduled_post, post_params)

            error ->
              error
          end

        # Regular update (not involving scheduling)
        true ->
          PhoenixKitPosts.update_post(post, post_params)
      end

    case result do
      {:ok, saved_post} ->
        # Handle tags
        if tags != [] do
          PhoenixKitPosts.add_tags_to_post(saved_post, tags)
        end

        {:noreply,
         socket
         |> put_flash(:info, gettext("Post updated successfully"))
         |> push_navigate(to: Routes.path("/admin/posts/#{saved_post.uuid}"))}

      {:error, _error} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Failed to update post"))
         |> assign(:form, Component.to_form(post_params, as: :post))}
    end
  rescue
    e ->
      require Logger
      Logger.error("Post save failed: #{Exception.message(e)}")
      {:noreply, put_flash(socket, :error, gettext("Something went wrong. Please try again."))}
  end

  defp load_form_data(socket) do
    # Load user's groups for selection
    user_groups = PhoenixKitPosts.list_user_groups(socket.assigns.current_user.uuid)

    # Load existing tags if editing
    selected_tags =
      if Map.get(socket.assigns.post, :uuid) do
        Enum.map(Map.get(socket.assigns.post, :tags, []) || [], & &1.name)
      else
        []
      end

    # Load existing groups if editing
    selected_groups =
      if Map.get(socket.assigns.post, :uuid) do
        Enum.map(Map.get(socket.assigns.post, :groups, []) || [], & &1.uuid)
      else
        []
      end

    # Load settings
    max_media = String.to_integer(Settings.get_setting("posts_max_media", "10"))

    # Clamped to the real column width: the counter and the `maxlength` these
    # feed are what invite the user to type, and `Post.changeset/2` refuses
    # anything the `varchar` cannot hold. A setting above the column is an
    # operator mistake the form should absorb, not advertise.
    widths = Post.column_widths()

    max_title_length =
      Settings.get_setting("posts_max_title_length", "255")
      |> String.to_integer()
      |> min(widths.title)

    max_subtitle_length =
      Settings.get_setting("posts_max_subtitle_length", "500")
      |> String.to_integer()
      |> min(widths.sub_title)

    max_content_length =
      String.to_integer(Settings.get_setting("posts_max_content_length", "50000"))

    max_tags = String.to_integer(Settings.get_setting("posts_max_tags", "20"))
    default_status = Settings.get_setting("posts_default_status", "draft")
    allow_scheduling = Settings.get_boolean_setting("posts_allow_scheduling", true)
    allow_groups = Settings.get_boolean_setting("posts_allow_groups", true)
    seo_auto_slug = Settings.get_boolean_setting("posts_seo_auto_slug", true)

    socket
    |> assign(:user_groups, user_groups)
    |> assign(:selected_tags, selected_tags)
    |> assign(:selected_groups, selected_groups)
    |> assign(:max_media, max_media)
    |> assign(:max_title_length, max_title_length)
    |> assign(:max_subtitle_length, max_subtitle_length)
    |> assign(:max_content_length, max_content_length)
    |> assign(:max_tags, max_tags)
    |> assign(:default_status, default_status)
    |> assign(:allow_scheduling, allow_scheduling)
    |> assign(:allow_groups, allow_groups)
    |> assign(:seo_auto_slug, seo_auto_slug)
    |> assign(:editor_mode, default_editor_mode())
    |> assign(:show_media_selector, false)
    |> assign(:inserting_media_type, nil)
    |> assign(:media_selector_mode, :single)
    |> load_post_images()
  end

  # Site-wide default editor mode for the post content editor (admin-set
  # under Settings → Content Editor). Settings reads can raise when no repo
  # is configured, same as `PhoenixKitPosts.enabled?/0` — hence the rescue.
  # Mirrors phoenix_kit_comments, which reads the same setting.
  defp default_editor_mode do
    __normalize_editor_mode__(Settings.get_editor_mode())
  rescue
    _ -> @default_editor_mode
  end

  @doc false
  # Public only so the mode contract can be pinned by a unit test. Leaf's mode
  # clauses have no catch-all, so a string setting value or anything
  # unrecognised must be normalised here rather than blowing up inside Leaf.
  def __normalize_editor_mode__(mode) when mode in @leaf_editor_modes, do: mode

  def __normalize_editor_mode__(mode) when is_binary(mode) do
    Enum.find(@leaf_editor_modes, @default_editor_mode, &(to_string(&1) == mode))
  end

  def __normalize_editor_mode__(_mode), do: @default_editor_mode

  defp load_post_images(socket) do
    post_uuid = Map.get(socket.assigns.post, :uuid)

    post_images =
      if post_uuid do
        PhoenixKitPosts.list_post_media(post_uuid, preload: [:file])
      else
        []
      end

    assign(socket, :post_images, post_images)
  end

  defp maybe_generate_slug(post_params) do
    seo_auto_slug = Settings.get_setting("posts_seo_auto_slug", "true") == "true"
    slug = Map.get(post_params, "slug", "")
    title = Map.get(post_params, "title", "")

    if seo_auto_slug and (slug == "" or is_nil(slug)) and title != "" do
      # Generate slug from title
      # Core's rule, not a local copy. The pipeline this replaced deleted every
      # non-ASCII character, so a Cyrillic title produced an EMPTY slug — which
      # the form then treated as "no slug yet" on every subsequent save.
      generated_slug = Slug.slugify(title, transliterate: true)

      Map.put(post_params, "slug", generated_slug)
    else
      post_params
    end
  end

  # Convert scheduled_at from the editor's local time to UTC when saving,
  # and keep the zone it was typed in next to it. A value that does not
  # parse is left as typed for the changeset to reject; a DateTime passes
  # through.
  defp convert_scheduled_at_to_utc(post_params, user) do
    # The zone is the server's to say: whatever the form carried is dropped,
    # and it is set only alongside a schedule this editor typed.
    post_params = Map.delete(post_params, "time_zone")

    case Map.get(post_params, "scheduled_at") do
      value when is_binary(value) and value != "" ->
        case ScheduleInput.from_input(value, user) do
          {:ok, utc} ->
            post_params
            |> Map.put("scheduled_at", utc)
            |> Map.put("time_zone", ScheduleInput.editor_tz(user))

          :error ->
            post_params
        end

      _ ->
        post_params
    end
  end
end
