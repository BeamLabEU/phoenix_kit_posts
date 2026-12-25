defmodule PhoenixKitPosts.Web.GroupEdit do
  @moduledoc """
  LiveView for creating and editing post groups (collections).

  Groups are user-specific collections for organizing posts. Each user can
  create groups with unique slugs within their own collection (Pinterest-style).

  ## Features

  - **Group Creation**: Create new groups with name, description, slug
  - **Group Editing**: Update existing group details
  - **Slug Management**: Auto-generate or manually set URL-friendly slugs
  - **Visibility Control**: Public or private group settings
  - **Validation**: Ensure slug uniqueness within user's groups
  - **Access**: an existing group is edited by its owner or a holder of
    `posts.manage_all` (`Access.can_manage_group?/2`), checked when the form
    loads and again on every save. Editing never changes the owner.

  ## Route

  - New group: `{prefix}/admin/posts/groups/new`
  - Edit group: `{prefix}/admin/posts/groups/:id/edit`

  Note: `{prefix}` is your configured PhoenixKit URL prefix (default: `/phoenix_kit`).
  """

  use PhoenixKitWeb, :live_view
  # Rebind gettext macros to the posts module's own catalogs (priv/gettext).
  # Must stay directly under the `use PhoenixKitWeb` line: the backend is
  # resolved at each call site's expansion, so a gettext/1 written above
  # this line would still bind to core's backend.
  use Gettext, backend: PhoenixKitPosts.Gettext

  alias Phoenix.Component

  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes
  alias PhoenixKit.Utils.Slug
  alias PhoenixKitPosts.Access
  alias PhoenixKitPosts.Web.Dates
  alias PhoenixKitWeb.Actor

  # What the form offers; a save passes on nothing else.
  @form_fields ~w(name slug description visibility)

  @impl true
  def mount(_params, _session, socket) do
    if Settings.get_boolean_setting("posts_allow_groups", true) do
      socket =
        socket
        # Trail: Admin Panel / Posts / Groups / New group, or
        # / Posts / Groups / <group name> on an edit (the tab reads
        # "Edit <name>"). Title and crumbs land in handle_params.
        |> assign(:page_title, gettext("Group"))
        |> assign(:page_section, gettext("Posts"))
        |> assign(:page_section_path, Routes.path("/admin/posts"))
        |> assign(:page_crumbs, [groups_crumb()])
        |> assign(:project_title, Settings.get_project_title())
        |> assign(:current_user, socket.assigns[:phoenix_kit_current_user])
        |> assign(:group, nil)
        |> assign(:own_group, true)
        |> assign(:form, nil)

      {:ok, socket}
    else
      {:ok,
       socket
       |> put_flash(:error, gettext("Groups feature is not enabled"))
       |> push_navigate(to: Routes.path("/admin/posts"))}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    group_uuid = Map.get(params, "id")

    {:noreply,
     load_group_form(
       socket,
       group_uuid,
       socket.assigns.current_user,
       socket.assigns.project_title
     )}
  end

  defp groups_crumb do
    %{label: gettext("Groups"), path: Routes.path("/admin/posts/groups")}
  end

  # An edit page names the group: the header shows its name, the browser tab
  # reads "Edit <name>", and the trail stops at the Groups list. A group has
  # no page of its own, so the name is not a link. A save leaves the page.
  defp assign_edit_titles(socket, group) do
    name =
      case group.name && String.trim(group.name) do
        blank when blank in [nil, ""] -> gettext("Untitled")
        _ -> group.name
      end

    socket
    |> assign(:page_title, gettext("Edit %{name}", name: name))
    |> assign(:page_heading, name)
    |> assign(:page_crumbs, [groups_crumb()])
  end

  defp load_group_form(socket, nil, current_user, project_title) do
    form_data = %{
      "name" => "",
      "description" => "",
      "slug" => "",
      "visibility" => "public"
    }

    form = Component.to_form(form_data, as: :post_group)

    socket
    |> assign(:page_title, gettext("New group"))
    |> assign(:page_crumbs, [groups_crumb()])
    |> assign(:project_title, project_title)
    |> assign(:group, %{uuid: nil, user_uuid: current_user.uuid})
    |> assign(:own_group, true)
    |> assign(:form, form)
    |> assign(:current_user, current_user)
  end

  defp load_group_form(socket, group_uuid, current_user, project_title) do
    case PhoenixKitPosts.get_group(group_uuid) do
      nil ->
        socket
        |> put_flash(:error, gettext("Group not found"))
        |> push_navigate(to: Routes.path("/admin/posts/groups"))

      group ->
        load_existing_group(socket, group, current_user, project_title)
    end
  end

  defp load_existing_group(socket, group, current_user, project_title) do
    if Access.can_manage_group?(socket.assigns[:phoenix_kit_current_scope], group) do
      form_data = %{
        "name" => group.name || "",
        "description" => group.description || "",
        "slug" => group.slug || "",
        "visibility" => if(group.is_public, do: "public", else: "private")
      }

      form = Component.to_form(form_data, as: :post_group)

      socket
      |> assign_edit_titles(group)
      |> assign(:project_title, project_title)
      |> assign(:group, group)
      # A `posts.manage_all` holder may be on someone else's group, where the
      # form's "you" and "your groups" would name the wrong person.
      |> assign(:own_group, group.user_uuid == current_user.uuid)
      |> assign(:form, form)
      |> assign(:current_user, current_user)
    else
      socket
      |> put_flash(:error, gettext("You don't have permission to edit this group"))
      |> push_navigate(to: Routes.path("/admin/posts/groups"))
    end
  end

  @impl true
  def handle_event("validate", %{"post_group" => group_params}, socket) do
    # Auto-generate slug from name if slug is empty
    group_params = maybe_generate_slug(group_params)
    form = Component.to_form(group_params, as: :post_group)

    {:noreply, assign(socket, :form, form)}
  end

  @impl true
  def handle_event("save", %{"post_group" => group_params}, socket) do
    # Auto-generate slug from name if slug is empty
    group_params = maybe_generate_slug(group_params)

    # The schema stores visibility as a boolean. The form's own "visibility"
    # stays in the params: the changeset does not cast it, and a refused save
    # re-renders the form from them — without it the select falls back to its
    # first option, so a group meant to be private would be saved public.
    #
    # Only the form's own fields go on: `PostGroup.changeset/2` also casts
    # `user_uuid`, `post_count`, `position` and `cover_image_uuid`, so a
    # crafted save could hand the group to another user or rewrite its
    # counter, its place in the owner's list or its cover.
    group_params =
      group_params
      |> Map.take(@form_fields)
      |> Map.put("is_public", Map.get(group_params, "visibility") == "public")

    # Re-checked here and not only when the form loaded: every write event
    # re-checks. The owner or a `posts.manage_all` holder, the same rule the
    # load-time check and `Web.Groups`' delete apply. A new group (no uuid
    # yet) is always the viewer's own: `save_group/3` creates it in their name.
    group = socket.assigns.group

    if Map.get(group, :uuid) &&
         !Access.can_manage_group?(socket.assigns[:phoenix_kit_current_scope], group) do
      {:noreply,
       put_flash(socket, :error, gettext("You don't have permission to edit this group"))}
    else
      save_group(
        socket,
        Map.get(group, :uuid) || group[:uuid],
        group_params
      )
    end
  end

  @impl true
  def handle_event("cancel", _params, socket) do
    {:noreply, push_navigate(socket, to: Routes.path("/admin/posts/groups"))}
  end

  ## --- Private Helper Functions ---

  defp save_group(socket, nil, group_params) do
    # Creating new group
    case PhoenixKitPosts.create_group(socket.assigns.current_user.uuid, group_params) do
      {:ok, _group} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Group created successfully"))
         |> push_navigate(to: Routes.path("/admin/posts/groups"))}

      {:error, _changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Failed to create group"))
         |> assign(:form, Component.to_form(group_params, as: :post_group))}
    end
  end

  defp save_group(socket, _group_uuid, group_params) do
    # Updating existing group
    case PhoenixKitPosts.update_group(socket.assigns.group, group_params, Actor.opts(socket)) do
      {:ok, _group} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Group updated successfully"))
         |> push_navigate(to: Routes.path("/admin/posts/groups"))}

      {:error, _changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Failed to update group"))
         |> assign(:form, Component.to_form(group_params, as: :post_group))}
    end
  end

  defp maybe_generate_slug(group_params) do
    slug = Map.get(group_params, "slug", "")
    name = Map.get(group_params, "name", "")

    if (slug == "" or is_nil(slug)) and name != "" do
      # Generate slug from name
      # Core's rule, not a local copy. The pipeline this replaced deleted every
      # non-ASCII character, so a Cyrillic title produced an EMPTY slug — which
      # the form then treated as "no slug yet" on every subsequent save.
      generated_slug = Slug.slugify(name, transliterate: true)

      Map.put(group_params, "slug", generated_slug)
    else
      group_params
    end
  end
end
