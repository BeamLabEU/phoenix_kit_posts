defmodule PhoenixKitPosts.Integration.PostTagsTest do
  @moduledoc """
  The post's tag set: `set_post_tags/2` makes a list the whole set (adding,
  removing, counting), and the editor saves the Tags card's chips plus the
  content's hashtags as that set. The card's input sits in its own form, so
  Enter there never submits the post.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias PhoenixKit.Settings
  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.{PostTag, Web}

  setup do
    {:ok, author: user_fixture()}
  end

  defp names(post) do
    PhoenixKitPosts.get_post(post.uuid, preload: [:tags]).tags
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  defp usage(name), do: Repo.get_by!(PostTag, name: name).usage_count

  describe "set_post_tags/2" do
    test "adds the missing, removes the rest, and counts both", ctx do
      post = post_fixture(ctx.author)
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(post, ["old", "keep"])

      {:ok, _} = PhoenixKitPosts.set_post_tags(post, ["keep", "new", "Keep"])

      assert names(post) == ["keep", "new"]
      assert usage("old") == 0
      assert usage("keep") == 1
      assert usage("new") == 1
    end

    test "an empty list removes every tag", ctx do
      post = post_fixture(ctx.author)
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(post, ["a", "b"])

      {:ok, []} = PhoenixKitPosts.set_post_tags(post, [])

      assert names(post) == []
      assert usage("a") == 0
    end
  end

  describe "normalize_tag_names/1" do
    test "one name per slug, first spelling kept, unusable names dropped" do
      assert PhoenixKitPosts.normalize_tag_names(["Elixir", " elixir ", "!!!", "OTP"]) ==
               ["Elixir", "OTP"]
    end
  end

  defp scope(user) do
    %Scope{
      user: user,
      authenticated?: true,
      cached_roles: MapSet.new(),
      cached_permissions: MapSet.new(["posts"])
    }
  end

  defp edit_socket(user, post) do
    socket = %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        flash: %{},
        current_user: user,
        phoenix_kit_current_user: user,
        phoenix_kit_current_scope: scope(user)
      }
    }

    {:ok, socket} = Web.Edit.mount(%{"id" => post.uuid}, %{}, socket)

    {:noreply, socket} =
      Web.Edit.handle_params(%{"id" => post.uuid}, "/admin/posts/#{post.uuid}/edit", socket)

    socket
  end

  defp event(socket, name, params) do
    {:noreply, socket} = Web.Edit.handle_event(name, params, socket)
    socket
  end

  defp save(socket, content) do
    socket
    |> Phoenix.Component.assign(:live_content, content)
    |> event("save", %{
      "post" => %{"type" => "post", "status" => "draft", "title" => socket.assigns.post.title}
    })
  end

  describe "the editor" do
    test "a removed chip is detached at save and a manual chip is attached", ctx do
      post = post_fixture(ctx.author, content: "Plain")
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(post, ["old", "keep"])

      ctx.author
      |> edit_socket(post)
      |> event("remove_tag", %{"tag" => "old"})
      |> event("add_tag", %{"tag" => %{"name" => "manual"}})
      |> save("Plain with #fresh")

      assert names(post) == ["fresh", "keep", "manual"]
      assert usage("old") == 0
    end

    test "removing a chip whose hashtag is still in the content keeps the tag", ctx do
      post = post_fixture(ctx.author, content: "About #elixir")
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(post, ["elixir"])

      ctx.author
      |> edit_socket(post)
      |> event("remove_tag", %{"tag" => "elixir"})
      |> save("About #elixir")

      assert names(post) == ["elixir"]
    end

    test "removing every chip and hashtag leaves the post untagged", ctx do
      post = post_fixture(ctx.author, content: "Plain")
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(post, ["gone"])

      ctx.author
      |> edit_socket(post)
      |> event("remove_tag", %{"tag" => "gone"})
      |> save("Plain")

      assert names(post) == []
    end

    test "add_tag ignores a spelling of a tag already chosen and stops at the limit", ctx do
      {:ok, _} = Settings.update_setting("posts_max_tags", "2")
      post = post_fixture(ctx.author)

      socket =
        ctx.author
        |> edit_socket(post)
        |> event("add_tag", %{"tag" => %{"name" => "elixir"}})
        |> event("add_tag", %{"tag" => %{"name" => "Elixir"}})

      assert socket.assigns.selected_tags == ["elixir"]

      socket =
        socket
        |> event("add_tag", %{"tag" => %{"name" => "otp"}})
        |> event("add_tag", %{"tag" => %{"name" => "beam"}})

      assert socket.assigns.selected_tags == ["elixir", "otp"]
      # Each Enter empties the box (a new input id).
      assert socket.assigns.tag_input_key == 4
    end

    test "the tag input belongs to its own form, outside the post form", ctx do
      post = post_fixture(ctx.author)
      socket = edit_socket(ctx.author, post)

      html = render_component(&Web.Edit.render/1, Map.delete(socket.assigns, :__changed__))

      assert html =~ ~r/<input[^>]*name="tag\[name\]"[^>]*form="tag-form"/s
      refute html =~ ~s(phx-keydown="add_tag")
      [_, after_post_form] = String.split(html, ~r/<form[^>]*id="post-form"/, parts: 2)
      [_post_form_body, rest] = String.split(after_post_form, "</form>", parts: 2)
      assert rest =~ ~r/<form[^>]*id="tag-form"[^>]*phx-submit="add_tag"/
    end
  end
end
