defmodule PhoenixKitPosts.Integration.PostListFiltersTest do
  @moduledoc """
  The admin list's group filter (`?group=<uuid>`, what the groups page's
  "View Posts" links to) and its pager. Callbacks are driven directly — this
  suite has no endpoint.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.Web

  setup do
    author = user_fixture()
    other = user_fixture()

    {:ok, group} =
      PhoenixKitPosts.create_group(author.uuid, %{name: "Field team", is_public: false})

    {:ok, author: author, other: other, group: group}
  end

  defp load(user, params, extra \\ %{}) do
    scope = %Scope{
      user: user,
      authenticated?: true,
      cached_roles: MapSet.new(),
      cached_permissions: MapSet.new(["posts"])
    }

    socket = %Phoenix.LiveView.Socket{
      assigns:
        Map.merge(
          %{
            __changed__: %{},
            flash: %{},
            phoenix_kit_current_scope: scope,
            phoenix_kit_current_user: user,
            current_user: user,
            per_page: 20,
            bulk_uuids: [],
            loading: true
          },
          extra
        )
    }

    {:noreply, socket} = Web.Posts.handle_params(params, "/admin/posts", socket)
    socket.assigns
  end

  defp render_list(assigns) do
    assigns
    |> Map.merge(%{url_path: "/admin/posts", current_locale: "en", flash: %{}})
    |> Web.Posts.render()
    |> Phoenix.LiveViewTest.rendered_to_string()
  end

  defp uuids(assigns), do: assigns.posts |> Enum.map(& &1.uuid) |> Enum.sort()

  describe "?group=" do
    test "lists only that group's posts, and counts only them", ctx do
      inside = post_fixture(ctx.author)
      _outside = post_fixture(ctx.author)
      {:ok, 1} = PhoenixKitPosts.add_posts_to_group([inside.uuid], ctx.group.uuid)

      assigns = load(ctx.author, %{"group" => ctx.group.uuid})

      assert uuids(assigns) == [inside.uuid]
      assert assigns.total_count == 1
    end

    test "combines with the other filters", ctx do
      draft = post_fixture(ctx.author)
      public = post_fixture(ctx.author, status: "public")
      {:ok, 2} = PhoenixKitPosts.add_posts_to_group([draft.uuid, public.uuid], ctx.group.uuid)

      assigns = load(ctx.author, %{"group" => ctx.group.uuid, "status" => "public"})

      assert uuids(assigns) == [public.uuid]
    end

    test "an empty group lists nothing", ctx do
      post_fixture(ctx.author)

      assigns = load(ctx.author, %{"group" => ctx.group.uuid})

      assert assigns.posts == []
      assert assigns.total_count == 0
    end

    test "another user's private group is ignored, so its posts are not revealed", ctx do
      inside = post_fixture(ctx.author, status: "public")
      outside = post_fixture(ctx.author, status: "public")
      {:ok, 1} = PhoenixKitPosts.add_posts_to_group([inside.uuid], ctx.group.uuid)

      assigns = load(ctx.other, %{"group" => ctx.group.uuid})

      assert assigns.filter_group == "all"
      assert inside.uuid in uuids(assigns)
      assert outside.uuid in uuids(assigns)
    end

    test "a value that is no uuid is ignored, not a crash", ctx do
      post = post_fixture(ctx.author)

      assigns = load(ctx.author, %{"group" => "nonsense"})

      assert assigns.filter_group == "all"
      assert post.uuid in uuids(assigns)
    end
  end

  describe "?tag=" do
    test "lists only posts with that tag, and counts only them", ctx do
      tagged = post_fixture(ctx.author, status: "public")
      _untagged = post_fixture(ctx.author, status: "public")
      {:ok, [tag]} = PhoenixKitPosts.add_tags_to_post(tagged, ["spring"])

      assigns = load(ctx.author, %{"tag" => tag.uuid})

      assert assigns.filter_tag == tag.uuid
      assert uuids(assigns) == [tagged.uuid]
      assert assigns.total_count == 1
    end

    test "Refresh drops a tag filter whose tag is no longer on any post", ctx do
      tagged = post_fixture(ctx.author, status: "public")
      other = post_fixture(ctx.author, status: "public")
      {:ok, [tag]} = PhoenixKitPosts.add_tags_to_post(tagged, ["spring"])

      assigns = load(ctx.author, %{"tag" => tag.uuid})
      assert uuids(assigns) == [tagged.uuid]

      # Deleted elsewhere while this page is open.
      {:ok, _} = PhoenixKitPosts.delete_post(tagged)

      {:noreply, s} =
        Web.Posts.handle_event("refresh", %{}, %Phoenix.LiveView.Socket{assigns: assigns})

      # The select no longer has the tag, so the list is not filtered by it.
      assert s.assigns.tags == []
      assert s.assigns.filter_tag == "all"
      assert uuids(s.assigns) == [other.uuid]
    end

    test "Refresh drops a group filter whose group is gone", ctx do
      inside = post_fixture(ctx.author)
      outside = post_fixture(ctx.author)
      {:ok, 1} = PhoenixKitPosts.add_posts_to_group([inside.uuid], ctx.group.uuid)

      assigns = load(ctx.author, %{"group" => ctx.group.uuid})
      assert uuids(assigns) == [inside.uuid]

      {:ok, _} = PhoenixKitPosts.delete_group(ctx.group)

      {:noreply, s} =
        Web.Posts.handle_event("refresh", %{}, %Phoenix.LiveView.Socket{assigns: assigns})

      assert s.assigns.filter_group == "all"
      assert uuids(s.assigns) == Enum.sort([inside.uuid, outside.uuid])
    end

    test "the select offers the tags on posts the viewer may see", ctx do
      published = post_fixture(ctx.author, status: "public")
      draft = post_fixture(ctx.author, status: "draft")
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(published, ["open"])
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(draft, ["secret plan"])

      tag_names = fn assigns -> assigns.tags |> Enum.map(& &1.name) |> Enum.sort() end

      assert tag_names.(load(ctx.author, %{})) == ["open", "secret plan"]
      # Another user without `posts.view_all` never learns the draft's tag.
      assert tag_names.(load(ctx.other, %{})) == ["open"]
    end

    test "a tag used only on a post the viewer may not see is ignored", ctx do
      draft = post_fixture(ctx.author, status: "draft")
      public = post_fixture(ctx.author, status: "public")
      {:ok, [tag]} = PhoenixKitPosts.add_tags_to_post(draft, ["hidden"])

      assigns = load(ctx.other, %{"tag" => tag.uuid})

      assert assigns.filter_tag == "all"
      assert uuids(assigns) == [public.uuid]
    end

    test "a value that is no tag is ignored, not a crash", ctx do
      post = post_fixture(ctx.author)

      assigns = load(ctx.author, %{"tag" => "nonsense"})

      assert assigns.filter_tag == "all"
      assert post.uuid in uuids(assigns)
    end

    test "the tag list is read once, not on every filter or page change", ctx do
      first = post_fixture(ctx.author, status: "public")
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(first, ["early"])

      assigns = load(ctx.author, %{})
      assert Enum.map(assigns.tags, & &1.name) == ["early"]

      later = post_fixture(ctx.author, status: "public")
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(later, ["late"])

      {:noreply, s} =
        Web.Posts.handle_params(
          %{"page" => "1"},
          "/admin/posts",
          %Phoenix.LiveView.Socket{assigns: assigns}
        )

      assert Enum.map(s.assigns.tags, & &1.name) == ["early"]

      # Refresh reads it again.
      {:noreply, s} = Web.Posts.handle_event("refresh", %{}, s)
      assert Enum.map(s.assigns.tags, & &1.name) == ["early", "late"]
    end

    test "offers at most 200 tags, the most used, and keeps a filter outside them", ctx do
      post = post_fixture(ctx.author, status: "public")
      refute render_list(load(ctx.author, %{})) =~ "most used tags"
      names = for n <- 1..200, do: "t#{String.pad_leading(Integer.to_string(n), 3, "0")}"
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(post, names)

      # Exactly as many as the menu lists: nothing is cut, so no note.
      full = load(ctx.author, %{})
      assert length(full.tags) == 200
      refute render_list(full) =~ "most used tags"

      # Used once, like the others, and last by name: outside the cap.
      rare_post = post_fixture(ctx.author, status: "public")
      {:ok, [rare]} = PhoenixKitPosts.add_tags_to_post(rare_post, ["zz_rare"])
      # Used twice: inside the cap.
      {:ok, [popular]} = PhoenixKitPosts.add_tags_to_post(rare_post, ["t200"])

      assigns = load(ctx.author, %{})
      assert length(assigns.tags) == 200
      refute Enum.any?(assigns.tags, &(&1.uuid == rare.uuid))
      assert Enum.any?(assigns.tags, &(&1.uuid == popular.uuid))
      assert Enum.map(assigns.tags, & &1.name) == Enum.sort(Enum.map(assigns.tags, & &1.name))

      # The menu says it is cut.
      assert render_list(assigns) =~ "Only the 200 most used tags are listed."

      filtered = load(ctx.author, %{"tag" => rare.uuid})
      assert filtered.filter_tag == rare.uuid
      assert Enum.any?(filtered.tags, &(&1.uuid == rare.uuid))
      assert uuids(filtered) == [rare_post.uuid]
    end
  end

  describe "the search box" do
    # A form with `phx-change` but no `phx-submit` is submitted by the browser
    # on Enter, to `?search[query]=…` — a nested param this page cannot render.
    test "Enter searches instead of leaving the form to the browser", ctx do
      html =
        ctx.author
        |> load(%{})
        |> Map.merge(%{url_path: "/admin/posts", current_locale: "en", flash: %{}})
        |> Web.Posts.render()
        |> Phoenix.LiveViewTest.rendered_to_string()

      assert html =~ ~r/<form[^>]*phx-submit="filter"/
    end

    test "the filter event puts the search in the URL", ctx do
      assigns = load(ctx.author, %{"type" => "post"})

      {:noreply, s} =
        Web.Posts.handle_event(
          "filter",
          %{"search" => %{"query" => " spring "}},
          %Phoenix.LiveView.Socket{assigns: assigns}
        )

      {:live, :patch, %{to: to}} = s.redirected
      assert %{"search" => "spring", "type" => "post"} = URI.decode_query(URI.parse(to).query)
    end
  end

  describe "the stats cards" do
    test "count unlisted posts, so the cards add up to the total", ctx do
      post_fixture(ctx.author, status: "draft")
      post_fixture(ctx.author, status: "unlisted")

      assigns = load(ctx.author, %{})
      assert assigns.stats.unlisted == 1

      assert assigns.stats.total ==
               assigns.stats.drafts + assigns.stats.public + assigns.stats.unlisted +
                 assigns.stats.scheduled

      html = render_list(assigns)
      assert html =~ ~r/data-stat="unlisted".*?<span[^>]*>Unlisted<\/span>/s
    end
  end

  describe "the pager" do
    test "counts what the viewer may see, not posts the list hides", ctx do
      post_fixture(ctx.author, status: "draft")
      post_fixture(ctx.author, status: "public")

      before = load(ctx.other, %{}).total_count
      post_fixture(ctx.author, status: "draft")

      assert load(ctx.other, %{}).total_count == before
    end

    test "keeps the filters on the next and previous links", ctx do
      posts = for _ <- 1..3, do: post_fixture(ctx.author)
      {:ok, 3} = PhoenixKitPosts.add_posts_to_group(Enum.map(posts, & &1.uuid), ctx.group.uuid)

      html =
        ctx.author
        |> load(%{"group" => ctx.group.uuid, "page" => "2"}, %{per_page: 1})
        |> Map.merge(%{url_path: "/admin/posts", current_locale: "en", flash: %{}})
        |> Web.Posts.render()
        |> Phoenix.LiveViewTest.rendered_to_string()

      pages =
        ~r|href="[^"]*/admin/posts\?([^"]*)"|
        |> Regex.scan(html, capture: :all_but_first)
        |> List.flatten()
        |> Enum.map(&(&1 |> String.replace("&amp;", "&") |> URI.decode_query()))

      assert %{"page" => "1", "group" => ctx.group.uuid} in pages
      assert %{"page" => "3", "group" => ctx.group.uuid} in pages
    end

    test "the first and the last page are one press away, the current one is marked", ctx do
      for _ <- 1..9, do: post_fixture(ctx.author)

      html =
        ctx.author
        |> load(%{"page" => "5"}, %{per_page: 1})
        |> render_list()

      assert html =~ ~r/href="[^"]*page=1"/
      assert html =~ ~r/href="[^"]*page=9"/
      assert html =~ ~r/aria-current="page"[^>]*>\s*5\s*</
    end
  end

  describe "a page past the end" do
    test "shows the last page, whatever the number asked for", ctx do
      for _ <- 1..3, do: post_fixture(ctx.author)

      for page <- ["4", "999", "99999999999999999999999"] do
        assigns = load(ctx.author, %{"page" => page}, %{per_page: 2})
        assert assigns.page == 2, "?page=#{page}"
        assert length(assigns.posts) == 1
      end
    end

    test "deleting the last page's only post goes to the page before it", ctx do
      for _ <- 1..3, do: post_fixture(ctx.author)

      assigns = load(ctx.author, %{"page" => "2"}, %{per_page: 2})
      assert [last] = assigns.posts

      {:noreply, s} =
        Web.Posts.handle_event(
          "delete_post",
          %{"id" => last.uuid},
          %Phoenix.LiveView.Socket{assigns: assigns}
        )

      assert s.assigns.page == 1
      assert length(s.assigns.posts) == 2
      refute render_list(s.assigns) =~ "No posts found"
    end

    test "an empty list is page 1 with no pager", ctx do
      assigns = load(ctx.author, %{"page" => "5"})
      assert {assigns.page, assigns.total_pages, assigns.posts} == {1, 1, []}
      refute render_list(assigns) =~ "aria-current"
    end
  end

  describe "malformed query strings" do
    test "a page that is not a positive integer reads as page 1", ctx do
      post = post_fixture(ctx.author)

      for page <- ["abc", "0", "-3", "2x", ""] do
        assigns = load(ctx.author, %{"page" => page})
        assert assigns.page == 1, "?page=#{page}"
        assert uuids(assigns) == [post.uuid]
      end
    end

    test "a filter that is not a string reads as its default", ctx do
      post = post_fixture(ctx.author)

      assigns =
        load(ctx.author, %{
          "search" => ["x"],
          "type" => %{"a" => "b"},
          "status" => ["draft"],
          "group" => ["x"],
          "page" => ["2"]
        })

      assert assigns.search_query == ""
      assert assigns.filter_type == "all"
      assert assigns.filter_status == "all"
      assert assigns.filter_group == "all"
      assert assigns.page == 1
      assert uuids(assigns) == [post.uuid]
    end
  end

  describe "malformed event params" do
    # Event params are client-supplied too, and the query-string hardening
    # above does not reach them: the "filter" event read them raw.
    test "a filter event with non-string values does not crash the page", ctx do
      assigns = load(ctx.author, %{"type" => "post"})
      socket = %Phoenix.LiveView.Socket{assigns: assigns}

      for params <- [
            %{"search" => %{"query" => ["x"]}},
            %{"search" => %{"query" => %{"a" => "b"}}},
            %{"filter" => %{"type" => ["post"]}},
            %{"filter" => %{"status" => %{"a" => "b"}}}
          ] do
        assert {:noreply, _socket} = Web.Posts.handle_event("filter", params, socket)
      end
    end

    test "a filter event with a valid search still patches the URL", ctx do
      assigns = load(ctx.author, %{"type" => "post"})

      {:noreply, s} =
        Web.Posts.handle_event(
          "filter",
          %{"search" => %{"query" => " spring "}, "filter" => %{"status" => "draft"}},
          %Phoenix.LiveView.Socket{assigns: assigns}
        )

      {:live, :patch, %{to: to}} = s.redirected

      assert %{"search" => "spring", "status" => "draft", "type" => "post"} =
               URI.decode_query(URI.parse(to).query)
    end
  end
end
