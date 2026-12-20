defmodule PhoenixKitPosts.Web.Groups do
  @moduledoc """
  LiveView for managing user's post groups (collections).

  Groups are user-specific collections for organizing posts (Pinterest-style).
  Each user can create groups with unique slugs within their own collection.

  ## Features

  - **Group Management**: Create, view, edit, delete groups
  - **Post Organization**: See post count for each group
  - **Search & Filter**: Find groups by name or description
  - **Privacy Control**: Public/private group settings
  - **Slug Management**: URL-friendly unique identifiers

  ## Route

  This LiveView is mounted at `{prefix}/admin/posts/groups` and requires
  appropriate permissions.

  Note: `{prefix}` is your configured PhoenixKit URL prefix (default: `/phoenix_kit`).
  """

  use PhoenixKitWeb, :live_view
  # Rebind gettext macros to the posts module's own catalogs (priv/gettext).
  # Must stay directly under the `use PhoenixKitWeb` line: the backend is
  # resolved at each call site's expansion, so a gettext/1 written above
  # this line would still bind to core's backend.
  use Gettext, backend: PhoenixKitPosts.Gettext

  require Logger

  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes

  @impl true
  def mount(_params, _session, socket) do
    if Settings.get_boolean_setting("posts_allow_groups", true) do
      socket =
        socket
        # Trail: Admin Panel / Posts / Groups.
        |> assign(:page_title, gettext("Groups"))
        |> assign(:page_section, gettext("Posts"))
        |> assign(:page_section_path, Routes.path("/admin/posts"))
        |> assign(:page_crumbs, [])
        |> assign(:page_subtitle, "Organize your posts into collections")
        |> assign(:project_title, Settings.get_project_title())
        |> assign(:current_user, socket.assigns[:phoenix_kit_current_user])
        |> assign(:groups, [])
        |> assign(:search_query, "")
        |> assign(:loading, true)

      {:ok, socket}
    else
      {:ok,
       socket
       |> put_flash(:error, "Groups feature is not enabled")
       |> push_navigate(to: Routes.path("/admin/posts"))}
    end
  end

  @impl true
  def handle_params(_params, _uri, socket) do
    {:noreply, load_groups(socket)}
  end

  @impl true
  def handle_event("search", %{"search" => %{"query" => query}}, socket) when is_binary(query) do
    {:noreply,
     socket
     |> assign(:search_query, query)
     |> load_groups()}
  end

  # Event params are client-supplied: any other shape is ignored rather
  # than crashing the page with a FunctionClauseError, and a query that is
  # not a string never reaches `String.trim/1` in the search filter.
  def handle_event("search", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_event("clear_search", _params, socket) do
    {:noreply,
     socket
     |> assign(:search_query, "")
     |> load_groups()}
  end

  @impl true
  def handle_event("view_group", %{"id" => group_uuid}, socket) do
    {:noreply, push_navigate(socket, to: Routes.path("/admin/posts?group=#{group_uuid}"))}
  end

  @impl true
  def handle_event("edit_group", %{"id" => group_uuid}, socket) do
    {:noreply, push_navigate(socket, to: Routes.path("/admin/posts/groups/#{group_uuid}/edit"))}
  end

  @impl true
  def handle_event("delete_group", %{"id" => group_uuid}, socket) do
    case PhoenixKitPosts.get_group(group_uuid) do
      nil ->
        {:noreply, socket |> put_flash(:error, "Group not found")}

      group ->
        # Verify user owns this group
        if group.user_uuid == socket.assigns.current_user.uuid do
          case PhoenixKitPosts.delete_group(group) do
            {:ok, _} ->
              {:noreply,
               socket
               |> put_flash(:info, "Group deleted successfully")
               |> load_groups()}

            {:error, _} ->
              {:noreply, socket |> put_flash(:error, "Failed to delete group")}
          end
        else
          {:noreply,
           socket |> put_flash(:error, "You don't have permission to delete this group")}
        end
    end
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply,
     socket
     |> assign(:loading, true)
     |> load_groups()
     |> put_flash(:info, "Groups refreshed")}
  end

  ## --- Private Helper Functions ---

  defp load_groups(socket) do
    opts = [
      user_uuid: socket.assigns.current_user.uuid,
      preload: [:posts]
    ]

    # Add search filter if query is present
    opts =
      if socket.assigns.search_query != "" do
        Keyword.put(opts, :search, socket.assigns.search_query)
      else
        opts
      end

    groups = PhoenixKitPosts.list_user_groups(socket.assigns.current_user.uuid, opts)

    socket
    |> assign(:groups, groups)
    |> assign(:loading, false)
  end

  defp format_visibility(true), do: "Public"
  defp format_visibility(false), do: "Private"
  defp format_visibility(_), do: "Unknown"

  defp visibility_badge_class(true), do: "badge-success"
  defp visibility_badge_class(false), do: "badge-warning"
  defp visibility_badge_class(_), do: "badge-ghost"
end
