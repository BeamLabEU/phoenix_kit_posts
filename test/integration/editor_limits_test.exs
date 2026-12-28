defmodule PhoenixKitPosts.Integration.EditorLimitsTest do
  @moduledoc """
  The settings the editor enforces at save (content length, tag count), the
  ones the settings page no longer offers because nothing implements them,
  the title/subtitle ranges that fit the columns, and the editor's slug row
  that no longer links to a route no package serves.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  import Ecto.Query
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias PhoenixKit.Settings
  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.{Post, Web}

  setup do
    {:ok, author: user_fixture()}
  end

  defp scope(user, permissions) do
    %Scope{
      user: user,
      authenticated?: true,
      cached_roles: MapSet.new(),
      cached_permissions: MapSet.new(permissions)
    }
  end

  defp socket(user, assigns, permissions \\ ["posts"]) do
    %Phoenix.LiveView.Socket{
      assigns:
        Map.merge(
          %{
            __changed__: %{},
            flash: %{},
            current_user: user,
            phoenix_kit_current_user: user,
            phoenix_kit_current_scope: scope(user, permissions)
          },
          assigns
        )
    }
  end

  defp save_new(user, title, content) do
    socket =
      socket(user, %{
        post: %{uuid: nil, user_uuid: user.uuid},
        content: content,
        live_content: nil
      })

    {:noreply, socket} =
      Web.Edit.handle_event(
        "save",
        %{"post" => %{"type" => "post", "status" => "draft", "title" => title}},
        socket
      )

    socket
  end

  defp by_title(title), do: Repo.all(from(p in Post, where: p.title == ^title))

  describe "posts_max_content_length" do
    test "a longer save is refused and says why", ctx do
      {:ok, _} = Settings.update_setting("posts_max_content_length", "100")

      s = save_new(ctx.author, "Too long", String.duplicate("a", 101))

      assert s.assigns.flash["error"] =~ "101"
      assert s.assigns.flash["error"] =~ "100"
      assert by_title("Too long") == []

      save_new(ctx.author, "Fits", String.duplicate("a", 100))
      assert [_] = by_title("Fits")
    end
  end

  describe "posts_max_tags" do
    test "only the first N hashtags become tags", ctx do
      {:ok, _} = Settings.update_setting("posts_max_tags", "2")

      save_new(ctx.author, "Tagged", "#one #two #three")

      [post] = by_title("Tagged")
      names = PhoenixKitPosts.get_post(post.uuid, preload: [:tags]).tags |> Enum.map(& &1.name)
      assert Enum.sort(names) == ["one", "two"]
    end

    test "a post already past the limit keeps its tags and gains none", ctx do
      post = post_fixture(ctx.author)
      {:ok, _} = PhoenixKitPosts.set_post_tags(post, ["one", "two", "three"])
      {:ok, _} = Settings.update_setting("posts_max_tags", "2")

      socket =
        socket(ctx.author, %{
          post: post,
          content: "Body #four",
          live_content: nil,
          selected_tags: ["one", "two", "three"]
        })

      {:noreply, _} =
        Web.Edit.handle_event(
          "save",
          %{"post" => %{"type" => "post", "status" => "draft", "title" => "Retitled"}},
          socket
        )

      saved = PhoenixKitPosts.get_post(post.uuid, preload: [:tags])
      assert saved.title == "Retitled"
      assert saved.tags |> Enum.map(& &1.name) |> Enum.sort() == ["one", "three", "two"]
    end

    test "a # typed into the tag box is not part of the name", ctx do
      socket = socket(ctx.author, %{selected_tags: [], tag_input_key: 0})

      {:noreply, s} =
        Web.Edit.handle_event("add_tag", %{"tag" => %{"name" => " #elixir "}}, socket)

      assert s.assigns.selected_tags == ["elixir"]
    end
  end

  describe "the settings page" do
    setup ctx do
      unless PhoenixKitPosts in PhoenixKit.ModuleRegistry.all_modules() do
        :ok = PhoenixKit.ModuleRegistry.register(PhoenixKitPosts)
        on_exit(fn -> PhoenixKit.ModuleRegistry.unregister(PhoenixKitPosts) end)
      end

      {:ok, _} = Settings.update_setting("posts_enabled", "true")
      {:ok, admin: socket(ctx.author, %{}, ["posts", "posts.settings"])}
    end

    test "no longer stores reposts, approval or a mention limit", ctx do
      {:ok, _} = Settings.update_setting("posts_allow_reposts", "true")
      {:ok, _} = Settings.update_setting("posts_require_approval", "false")

      {:noreply, s} =
        Web.Settings.handle_event(
          "save",
          %{
            "settings" => %{
              "posts_allow_reposts" => "false",
              "posts_require_approval" => "true",
              "posts_max_mentions" => "3",
              "posts_max_tags" => "9"
            }
          },
          ctx.admin
        )

      assert s.assigns.flash["info"]
      assert Settings.get_setting("posts_max_tags") == "9"
      assert Settings.get_setting("posts_allow_reposts") == "true"
      assert Settings.get_setting("posts_require_approval") == "false"
      refute Settings.get_setting("posts_max_mentions") == "3"
    end

    test "title and subtitle limits stop at the columns' 255", ctx do
      for {key, label, bad} <- [
            {"posts_max_title_length", "Max Title Length", "256"},
            {"posts_max_subtitle_length", "Max Subtitle Length", "300"}
          ] do
        {:noreply, s} =
          Web.Settings.handle_event("save", %{"settings" => %{key => bad}}, ctx.admin)

        assert s.assigns.flash["error"] =~ label
        assert s.assigns.flash["error"] =~ "255"
        refute Settings.get_setting(key) == bad
      end

      {:noreply, s} =
        Web.Settings.handle_event(
          "save",
          %{"settings" => %{"posts_max_title_length" => "255"}},
          ctx.admin
        )

      assert s.assigns.flash["info"]
      assert Settings.get_setting("posts_max_title_length") == "255"
    end
  end

  describe "the settings form" do
    test "shows a title/subtitle limit stored above 255 as 255", ctx do
      {:ok, _} = Settings.update_setting("posts_max_title_length", "500")
      {:ok, _} = Settings.update_setting("posts_max_subtitle_length", "1000")

      socket = socket(ctx.author, %{}, ["posts", "posts.settings"])
      {:noreply, s} = Web.Settings.handle_params(%{}, "/admin/settings/posts", socket)

      assert s.assigns.posts_max_title_length == "255"
      assert s.assigns.posts_max_subtitle_length == "255"
    end
  end

  describe "the editor of a public post" do
    test "shows the slug as text, with no link to a /posts/ route", ctx do
      post = post_fixture(ctx.author, status: "public", slug: "hello-world")

      socket = socket(ctx.author, %{})
      {:ok, socket} = Web.Edit.mount(%{"id" => post.uuid}, %{}, socket)

      {:noreply, socket} =
        Web.Edit.handle_params(%{"id" => post.uuid}, "/admin/posts/#{post.uuid}/edit", socket)

      html = render_component(&Web.Edit.render/1, Map.delete(socket.assigns, :__changed__))

      assert html =~ "hello-world"
      refute html =~ ~s(href="/posts/hello-world")
      refute html =~ "Public URL"
    end

    test "counts the content as typed, not as loaded", ctx do
      post = post_fixture(ctx.author, content: "Body")

      {:ok, socket} = Web.Edit.mount(%{"id" => post.uuid}, %{}, socket(ctx.author, %{}))

      {:noreply, socket} =
        Web.Edit.handle_params(%{"id" => post.uuid}, "/admin/posts/#{post.uuid}/edit", socket)

      typed = String.duplicate("a", 123)
      {:noreply, socket} = Web.Edit.handle_info({:leaf_changed, %{markdown: typed}}, socket)

      html = render_component(&Web.Edit.render/1, Map.delete(socket.assigns, :__changed__))
      assert html =~ "123/50000"
    end
  end
end
