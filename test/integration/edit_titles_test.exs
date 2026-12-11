defmodule PhoenixKitPosts.Integration.EditTitlesTest do
  @moduledoc """
  An edit page names its record: the header shows the name (`page_heading`),
  the browser tab "Edit <name>" (`page_title`), and the trail stops at the
  list — the record is no longer a crumb.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  alias PhoenixKit.Settings
  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKit.Utils.Routes
  alias PhoenixKitPosts.Web

  setup do
    unless PhoenixKitPosts in PhoenixKit.ModuleRegistry.all_modules() do
      :ok = PhoenixKit.ModuleRegistry.register(PhoenixKitPosts)
      on_exit(fn -> PhoenixKit.ModuleRegistry.unregister(PhoenixKitPosts) end)
    end

    {:ok, _} = Settings.update_setting("posts_enabled", "true")
    {:ok, author: user_fixture()}
  end

  defp socket(user) do
    scope = %Scope{
      user: user,
      authenticated?: true,
      cached_roles: MapSet.new(),
      cached_permissions: MapSet.new(["posts"])
    }

    %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        flash: %{},
        phoenix_kit_current_scope: scope,
        phoenix_kit_current_user: user,
        current_user: user
      }
    }
  end

  describe "Web.Edit" do
    test "names the post in the header and the tab, linked to its page", ctx do
      post = post_fixture(ctx.author, title: "Spring notes")

      {:noreply, s} =
        Web.Edit.handle_params(%{"id" => post.uuid}, "/edit", socket(ctx.author))

      assert s.assigns.page_title == "Edit Spring notes"
      assert s.assigns.page_heading == "Spring notes"
      assert s.assigns.page_heading_path == Routes.path("/admin/posts/#{post.uuid}")
      assert s.assigns.page_crumbs == []
    end

    test "a blank title reads Untitled, never \"Edit \"", ctx do
      post = post_fixture(ctx.author, title: "")

      {:noreply, s} =
        Web.Edit.handle_params(%{"id" => post.uuid}, "/edit", socket(ctx.author))

      assert s.assigns.page_title == "Edit Untitled"
      assert s.assigns.page_heading == "Untitled"
    end

    test "a new post has no heading", ctx do
      {:noreply, s} = Web.Edit.handle_params(%{}, "/new", socket(ctx.author))

      assert s.assigns.page_title == "New post"
      refute s.assigns[:page_heading]
    end
  end

  describe "Web.GroupEdit" do
    test "names the group in the header and the tab, trail up to Groups", ctx do
      {:ok, group} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Field team"})

      {:noreply, s} =
        Web.GroupEdit.handle_params(
          %{"id" => group.uuid},
          "/edit",
          socket(ctx.author) |> Phoenix.Component.assign(:project_title, "Site")
        )

      assert s.assigns.page_title == "Edit Field team"
      assert s.assigns.page_heading == "Field team"
      refute s.assigns[:page_heading_path]

      assert [%{path: path}] = s.assigns.page_crumbs
      assert path == Routes.path("/admin/posts/groups")
    end
  end
end
