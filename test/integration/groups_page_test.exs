defmodule PhoenixKitPosts.Integration.GroupsPageTest do
  @moduledoc """
  The groups page: "My groups" by default, or every group the viewer may see
  with `?show=all` — the same set the posts list's Group filter offers
  (`Access.group_list_opts/1`). Only the owner gets Edit and Delete, and a
  group's post count covers only the posts the viewer may see.

  Callbacks are driven directly with a real `Scope`; this suite has no
  endpoint.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  alias PhoenixKit.Settings
  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.Web

  setup do
    unless PhoenixKitPosts in PhoenixKit.ModuleRegistry.all_modules() do
      :ok = PhoenixKit.ModuleRegistry.register(PhoenixKitPosts)
      on_exit(fn -> PhoenixKit.ModuleRegistry.unregister(PhoenixKitPosts) end)
    end

    {:ok, _} = Settings.update_setting("posts_enabled", "true")

    owner = user_fixture()
    viewer = user_fixture()

    {:ok, own} = PhoenixKitPosts.create_group(viewer.uuid, %{name: "Viewer board"})

    {:ok, public} =
      PhoenixKitPosts.create_group(owner.uuid, %{name: "Owner public", is_public: true})

    {:ok, private} =
      PhoenixKitPosts.create_group(owner.uuid, %{name: "Owner private", is_public: false})

    {:ok, owner: owner, viewer: viewer, own: own, public: public, private: private}
  end

  defp scope_for(user, permissions) do
    %Scope{
      user: user,
      authenticated?: true,
      cached_roles: MapSet.new(),
      cached_permissions: MapSet.new(permissions)
    }
  end

  defp load(user, permissions, params) do
    socket = %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        flash: %{},
        phoenix_kit_current_scope: scope_for(user, permissions),
        current_user: user,
        search_query: "",
        groups: [],
        post_counts: %{}
      }
    }

    {:noreply, socket} = Web.Groups.handle_params(params, "/admin/posts/groups", socket)
    socket
  end

  defp names(socket), do: socket.assigns.groups |> Enum.map(& &1.name) |> Enum.sort()

  defp render(socket) do
    socket.assigns
    |> Map.merge(%{loading: false, url_path: "/admin/posts/groups", current_locale: "en"})
    |> Web.Groups.render()
    |> Phoenix.LiveViewTest.rendered_to_string()
  end

  test "lists only the viewer's own groups by default", ctx do
    socket = load(ctx.viewer, ["posts"], %{})

    assert socket.assigns.show == "mine"
    assert names(socket) == ["Viewer board"]
  end

  test "?show=all adds others' public groups, never their private ones", ctx do
    socket = load(ctx.viewer, ["posts"], %{"show" => "all"})

    assert socket.assigns.show == "all"
    assert names(socket) == ["Owner public", "Viewer board"]
  end

  test "?show=all with posts.view_all includes others' private groups", ctx do
    socket = load(ctx.viewer, ["posts", "posts.view_all"], %{"show" => "all"})

    assert names(socket) == ["Owner private", "Owner public", "Viewer board"]
  end

  test "an unknown ?show= reads as the default", ctx do
    assert names(load(ctx.viewer, ["posts"], %{"show" => "everything"})) == ["Viewer board"]
  end

  test "the search applies in both views", ctx do
    socket = load(ctx.viewer, ["posts"], %{"show" => "all"})

    {:noreply, s} =
      Web.Groups.handle_event("search", %{"search" => %{"query" => "owner"}}, socket)

    assert names(s) == ["Owner public"]
  end

  test "only the owner's groups carry Edit and Delete", ctx do
    html = ctx.viewer |> load(["posts", "posts.manage_all"], %{"show" => "all"}) |> render()

    assert html =~ ~s(phx-click="edit_group" phx-value-id="#{ctx.own.uuid}")
    refute html =~ ~s(phx-value-id="#{ctx.public.uuid}" class="btn btn-xs btn-ghost" title="Edit)
    refute html =~ ~r/phx-click="edit_group"\s+phx-value-id="#{ctx.public.uuid}"/
    refute html =~ ~r/phx-click="delete_group"\s+phx-value-id="#{ctx.public.uuid}"/
    assert html =~ ~r/phx-click="delete_group"\s+phx-value-id="#{ctx.own.uuid}"/
    # Someone else's group says whose it is (no view_all: username, never email).
    assert html =~ "by #{Map.get(ctx.owner, :username) || "Another user"}"
    refute html =~ "by #{ctx.owner.email}"
  end

  test "a group's post count leaves out posts the viewer may not see", ctx do
    published = post_fixture(ctx.owner, status: "public")
    draft = post_fixture(ctx.owner, status: "draft")
    {:ok, 2} = PhoenixKitPosts.add_posts_to_group([published.uuid, draft.uuid], ctx.public.uuid)

    viewer = load(ctx.viewer, ["posts"], %{"show" => "all"})
    assert viewer.assigns.post_counts[ctx.public.uuid] == 1

    owner = load(ctx.owner, ["posts"], %{})
    assert owner.assigns.post_counts[ctx.public.uuid] == 2
  end
end
