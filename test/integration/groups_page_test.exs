defmodule PhoenixKitPosts.Integration.GroupsPageTest do
  @moduledoc """
  The groups page: every group the viewer may see by default (`?show=all`,
  the same set the posts list's Group filter offers,
  `Access.group_list_opts/1`), or only their own with `?show=mine`. The owner
  or a `posts.manage_all` holder gets Edit and Delete, and a group's post
  count covers only the posts the viewer may see.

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

    owner = user_fixture(%{username: "boardowner#{System.unique_integer([:positive])}"})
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

  test "opens on all groups: own plus others' public ones, never their private ones", ctx do
    socket = load(ctx.viewer, ["posts"], %{})

    assert socket.assigns.show == "all"
    assert names(socket) == ["Owner public", "Viewer board"]
    assert names(load(ctx.viewer, ["posts"], %{"show" => "all"})) == names(socket)
  end

  test "?show=mine lists only the viewer's own groups", ctx do
    socket = load(ctx.viewer, ["posts"], %{"show" => "mine"})

    assert socket.assigns.show == "mine"
    assert names(socket) == ["Viewer board"]
  end

  test "?show=all with posts.view_all includes others' private groups", ctx do
    socket = load(ctx.viewer, ["posts", "posts.view_all"], %{"show" => "all"})

    assert names(socket) == ["Owner private", "Owner public", "Viewer board"]
  end

  test "an unknown ?show= reads as the default", ctx do
    assert names(load(ctx.viewer, ["posts"], %{"show" => "everything"})) ==
             ["Owner public", "Viewer board"]
  end

  test "the search applies in both views", ctx do
    socket = load(ctx.viewer, ["posts"], %{"show" => "all"})

    {:noreply, s} =
      Web.Groups.handle_event("search", %{"search" => %{"query" => "owner"}}, socket)

    assert names(s) == ["Owner public"]
  end

  test "without posts.manage_all only the viewer's own groups carry Edit and Delete", ctx do
    html = ctx.viewer |> load(["posts"], %{}) |> render()

    assert html =~ ~r/phx-click="edit_group"\s+phx-value-id="#{ctx.own.uuid}"/
    assert html =~ ~r/phx-click="delete_group"\s+phx-value-id="#{ctx.own.uuid}"/
    refute html =~ ~r/phx-click="edit_group"\s+phx-value-id="#{ctx.public.uuid}"/
    refute html =~ ~r/phx-click="delete_group"\s+phx-value-id="#{ctx.public.uuid}"/
  end

  test "posts.manage_all puts Edit and Delete on other people's groups too", ctx do
    html = ctx.viewer |> load(["posts", "posts.manage_all"], %{}) |> render()

    assert html =~ ~r/phx-click="edit_group"\s+phx-value-id="#{ctx.own.uuid}"/
    assert html =~ ~r/phx-click="edit_group"\s+phx-value-id="#{ctx.public.uuid}"/
    assert html =~ ~r/phx-click="delete_group"\s+phx-value-id="#{ctx.public.uuid}"/
    # Someone else's group says whose it is (no view_all: username, never email).
    assert html =~ "by #{ctx.owner.username}"
    refute html =~ ctx.owner.email
  end

  test "the owner label is the email for a posts.view_all holder", ctx do
    html = ctx.viewer |> load(["posts", "posts.view_all"], %{}) |> render()

    assert html =~ "by #{ctx.owner.email}"
    refute html =~ "by #{ctx.owner.username}"
  end

  test "an owner without a username is \"Another user\", never their email", ctx do
    nameless = user_fixture()
    {:ok, _} = PhoenixKitPosts.create_group(nameless.uuid, %{name: "Nameless", is_public: true})

    html = ctx.viewer |> load(["posts"], %{}) |> render()

    assert html =~ "by Another user"
    refute html =~ nameless.email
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

  test "a posts.manage_all holder deletes another user's group, and the feed names them", ctx do
    socket = load(ctx.viewer, ["posts", "posts.manage_all"], %{})

    {:noreply, s} =
      Web.Groups.handle_event("delete_group", %{"id" => ctx.public.uuid}, socket)

    assert s.assigns.flash["info"] =~ "deleted"
    assert PhoenixKitPosts.get_group(ctx.public.uuid) == nil
    assert_activity_count("group.deleted", ctx.public.uuid, 1)

    logged =
      Repo.one(
        from(a in "phoenix_kit_activities",
          where:
            a.action == "group.deleted" and a.resource_uuid == type(^ctx.public.uuid, Ecto.UUID),
          select: type(a.actor_uuid, Ecto.UUID)
        )
      )

    assert logged == ctx.viewer.uuid
  end

  test "a forged delete_group on another user's group is refused without posts.manage_all",
       ctx do
    socket = load(ctx.viewer, ["posts"], %{})

    {:noreply, s} =
      Web.Groups.handle_event("delete_group", %{"id" => ctx.public.uuid}, socket)

    assert s.assigns.flash["error"] =~ "permission"
    assert PhoenixKitPosts.get_group(ctx.public.uuid)
    assert_activity_count("group.deleted", ctx.public.uuid, 0)
  end

  describe "a long list" do
    test "is cut at 200 and the page says so; a search narrows it", ctx do
      for n <- 1..199 do
        {:ok, _} =
          PhoenixKitPosts.create_group(ctx.viewer.uuid, %{
            name: "Bulk #{String.pad_leading(Integer.to_string(n), 3, "0")}"
          })
      end

      # 199 + own + the owner's public one = 201 visible.
      socket = load(ctx.viewer, ["posts"], %{"show" => "all"})
      assert length(socket.assigns.groups) == 200
      assert socket.assigns.groups_cut
      assert render(socket) =~ "Showing the first 200 groups"

      {:noreply, s} =
        Web.Groups.handle_event("search", %{"search" => %{"query" => "Bulk 19"}}, socket)

      assert names(s) == [
               "Bulk 190",
               "Bulk 191",
               "Bulk 192",
               "Bulk 193",
               "Bulk 194",
               "Bulk 195",
               "Bulk 196",
               "Bulk 197",
               "Bulk 198",
               "Bulk 199"
             ]

      refute s.assigns.groups_cut
      refute render(s) =~ "Showing the first"
    end

    test "a short list is not marked as cut", ctx do
      socket = load(ctx.viewer, ["posts"], %{})
      refute socket.assigns.groups_cut
      refute render(socket) =~ "Showing the first"
    end
  end

  test "the search input waits for a pause in typing", ctx do
    assert ctx.viewer |> load(["posts"], %{}) |> render() =~
             ~r/name="search\[query\]"[^>]*phx-debounce="300"/s
  end
end
