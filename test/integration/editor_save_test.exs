defmodule PhoenixKitPosts.Integration.EditorSaveTest do
  @moduledoc """
  What a save from the post editor, the group form and the status buttons
  does to the row: the slug, the groups, the publish transition, a schedule
  that cannot be kept, and the reason given for a refused save.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  import Ecto.Query

  alias PhoenixKit.ScheduledJobs
  alias PhoenixKit.Settings
  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.{Post, PostGroup, Web}

  setup do
    {:ok, _} = Settings.update_setting("posts_seo_auto_slug", "true")
    {:ok, author: user_fixture(), other: user_fixture()}
  end

  defp socket(user, assigns, permissions \\ ["posts"]) do
    scope = %Scope{
      user: user,
      authenticated?: true,
      cached_roles: MapSet.new(),
      cached_permissions: MapSet.new(permissions)
    }

    %Phoenix.LiveView.Socket{
      assigns:
        Map.merge(
          %{
            __changed__: %{},
            flash: %{},
            current_user: user,
            phoenix_kit_current_scope: scope
          },
          assigns
        )
    }
  end

  defp new_post_socket(user, assigns \\ %{}) do
    socket(
      user,
      Map.merge(
        %{post: %{uuid: nil, user_uuid: user.uuid}, content: "Body", live_content: nil},
        assigns
      )
    )
  end

  defp edit_socket(user, post, assigns \\ %{}) do
    socket(user, Map.merge(%{post: post, content: post.content, live_content: nil}, assigns))
  end

  defp save(socket, params) do
    {:noreply, socket} =
      Web.Edit.handle_event(
        "save",
        %{"post" => Map.merge(%{"type" => "post", "status" => "draft"}, params)},
        socket
      )

    socket
  end

  defp by_title(title) do
    Repo.all(from(p in Post, where: p.title == ^title, order_by: p.inserted_at))
  end

  defp group_uuids(post) do
    PhoenixKitPosts.get_post(post.uuid, preload: [:groups]).groups |> Enum.map(& &1.uuid)
  end

  describe "the slug, with auto-slug on" do
    test "a second post with the same title is created, under its own slug", ctx do
      save(new_post_socket(ctx.author), %{"title" => "Hello"})
      s = save(new_post_socket(ctx.author), %{"title" => "Hello"})

      assert s.assigns.flash["info"]
      assert ["hello", "hello-2"] = "Hello" |> by_title() |> Enum.map(& &1.slug)
    end

    test "a retitle keeps the slug", ctx do
      post = post_fixture(ctx.author, title: "Hello", slug: "hello")

      save(edit_socket(ctx.author, post), %{"title" => "Hello World"})

      assert %{title: "Hello World", slug: "hello"} = Repo.get!(Post, post.uuid)
    end

    test "a post whose slug carries a suffix can be saved", ctx do
      _first = post_fixture(ctx.author, title: "Hello", slug: "hello")
      post = post_fixture(ctx.author, title: "Hello", slug: "hello-2")

      s = save(edit_socket(ctx.author, post), %{"title" => "Hello", "sub_title" => "again"})

      assert s.assigns.flash["info"]
      assert %{slug: "hello-2", sub_title: "again"} = Repo.get!(Post, post.uuid)
    end

    test "with auto-slug off the typed slug is used", ctx do
      {:ok, _} = Settings.update_setting("posts_seo_auto_slug", "false")

      save(new_post_socket(ctx.author), %{"title" => "Typed", "slug" => "my-own"})

      assert [%{slug: "my-own"}] = by_title("Typed")
    end
  end

  describe "a refused save of a scheduled post" do
    setup ctx do
      post = post_fixture(ctx.author, title: "Planned")
      {:ok, post} = PhoenixKitPosts.schedule_post(post, ~U[2999-01-01 10:00:00Z])
      {:ok, post: post}
    end

    for status <- ["public", "draft"] do
      test "keeps the schedule and its job (to #{status})", ctx do
        s =
          save(edit_socket(ctx.author, ctx.post), %{"title" => "", "status" => unquote(status)})

        assert s.assigns.flash["error"]

        assert %{status: "scheduled", scheduled_at: %DateTime{}} =
                 Repo.get!(Post, ctx.post.uuid)

        assert pending_jobs(ctx.post) == 1
      end
    end

    test "shows the time as typed, not converted to UTC", ctx do
      user = %{ctx.author | user_timezone: "Europe/Tallinn"}
      typed = "2001-06-01T10:00"

      s =
        save(edit_socket(user, ctx.post), %{
          "title" => "Planned",
          "status" => "scheduled",
          "scheduled_at" => typed
        })

      assert s.assigns.flash["error"]
      assert s.assigns.form.params["scheduled_at"] == typed
    end
  end

  defp pending_jobs(post) do
    Repo.aggregate(
      from(j in ScheduledJobs.ScheduledJob,
        where: j.resource_uuid == ^post.uuid and j.status == "pending"
      ),
      :count
    )
  end

  describe "a refused save" do
    test "says which field and why", ctx do
      s =
        ctx.author
        |> new_post_socket(%{content: ""})
        |> save(%{"title" => "No body"})

      assert s.assigns.flash["error"] =~ "Content"
      assert s.assigns.flash["error"] =~ "blank"
      assert by_title("No body") == []
    end

    test "a title with nothing to make a slug from is a form error, not a raise", ctx do
      s = save(new_post_socket(ctx.author), %{"title" => "???"})

      assert s.assigns.flash["error"] =~ "Slug"
      assert by_title("???") == []

      assert {:error, %Ecto.Changeset{}} =
               PhoenixKitPosts.create_post(ctx.author.uuid, %{title: "???", content: "x"})
    end

    test "a duplicate group slug is named", ctx do
      {:ok, _} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Trips"})

      {:noreply, s} =
        Web.GroupEdit.handle_event(
          "save",
          %{"post_group" => %{"name" => "Other", "slug" => "trips", "visibility" => "private"}},
          socket(ctx.author, %{group: %{uuid: nil}})
        )

      assert s.assigns.flash["error"] =~ "already have a group with this slug"
    end
  end

  describe "the group form's slug" do
    test "typing the name does not freeze a slug from its first letter", ctx do
      {:noreply, s} =
        Web.GroupEdit.handle_event(
          "validate",
          %{"post_group" => %{"name" => "T", "slug" => ""}},
          socket(ctx.author, %{group: %{uuid: nil}})
        )

      assert s.assigns.form[:slug].value == ""
    end

    test "an empty slug is made from the whole name at save", ctx do
      {:noreply, _} =
        Web.GroupEdit.handle_event(
          "save",
          %{"post_group" => %{"name" => "Travel Photos", "slug" => "", "visibility" => "public"}},
          socket(ctx.author, %{group: %{uuid: nil}})
        )

      assert %{slug: "travel-photos"} = Repo.get_by!(PostGroup, name: "Travel Photos")
    end
  end

  describe "the Groups card" do
    setup ctx do
      {:ok, mine} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Mine"})
      {:ok, second} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Second"})
      {:ok, theirs} = PhoenixKitPosts.create_group(ctx.other.uuid, %{name: "Theirs"})
      {:ok, mine: mine, second: second, theirs: theirs}
    end

    test "a new post goes into the ticked groups", ctx do
      ctx.author
      |> new_post_socket(%{user_groups: [ctx.mine, ctx.second]})
      |> save(%{"title" => "Grouped", "group_ids" => ["", ctx.mine.uuid]})

      [post] = by_title("Grouped")
      assert group_uuids(post) == [ctx.mine.uuid]
      assert Repo.get!(PostGroup, ctx.mine.uuid).post_count == 1
    end

    test "unticking takes the post out; a group not on the form is left alone", ctx do
      post = post_fixture(ctx.author)
      {:ok, _} = PhoenixKitPosts.add_post_to_group(post.uuid, ctx.mine.uuid)
      {:ok, _} = PhoenixKitPosts.add_post_to_group(post.uuid, ctx.theirs.uuid)

      ctx.author
      |> edit_socket(post, %{user_groups: [ctx.mine, ctx.second]})
      |> save(%{"title" => post.title, "group_ids" => ["", ctx.second.uuid]})

      assert Enum.sort(group_uuids(post)) == Enum.sort([ctx.second.uuid, ctx.theirs.uuid])
      assert Repo.get!(PostGroup, ctx.mine.uuid).post_count == 0
    end

    test "a crafted id for a group that was not offered is ignored", ctx do
      post = post_fixture(ctx.author)

      ctx.author
      |> edit_socket(post, %{user_groups: [ctx.mine]})
      |> save(%{"title" => post.title, "group_ids" => ["", ctx.theirs.uuid]})

      assert group_uuids(post) == []
    end

    test "a save without the card changes no membership", ctx do
      post = post_fixture(ctx.author)
      {:ok, _} = PhoenixKitPosts.add_post_to_group(post.uuid, ctx.mine.uuid)

      ctx.author
      |> edit_socket(post, %{user_groups: [ctx.mine]})
      |> save(%{"title" => post.title})

      assert group_uuids(post) == [ctx.mine.uuid]
    end
  end

  describe "publishing" do
    test "a new post saved as Public is published, with its date and its log entry", ctx do
      save(new_post_socket(ctx.author), %{"title" => "Live", "status" => "public"})

      [post] = by_title("Live")
      assert post.status == "public"
      assert post.published_at
      assert_activity_count("post.published", post.uuid, 1)
    end

    test "the editor's Status select publishes an existing draft the same way", ctx do
      post = post_fixture(ctx.author)

      save(edit_socket(ctx.author, post), %{"title" => "Renamed", "status" => "public"})

      assert %{status: "public", title: "Renamed", published_at: %DateTime{}} =
               Repo.get!(Post, post.uuid)

      assert_activity_count("post.published", post.uuid, 1)
    end

    test "the details page's Publish does too, and cancels a pending schedule", ctx do
      post = post_fixture(ctx.author)
      at = DateTime.utc_now() |> DateTime.add(3600) |> DateTime.truncate(:second)
      {:ok, scheduled} = PhoenixKitPosts.schedule_post(post, at)

      {:noreply, s} =
        Web.Details.handle_event(
          "change_status",
          %{"status" => "public"},
          socket(ctx.author, %{post: scheduled})
        )

      assert s.assigns.post.status == "public"

      assert %{status: "public", published_at: %DateTime{}, scheduled_at: nil} =
               Repo.get!(Post, post.uuid)

      assert_activity_count("post.published", post.uuid, 1)
      refute ScheduledJobs.get_pending_job_for_resource("post", post.uuid)
    end

    test "bulk publish counts only the posts it published", ctx do
      draft = post_fixture(ctx.author)
      public = post_fixture(ctx.author, status: "public")

      {:noreply, s} =
        Web.Posts.handle_event(
          "bulk_publish",
          %{"uuids" => [draft.uuid, public.uuid]},
          socket(ctx.author, list_assigns())
        )

      assert s.assigns.flash["info"] == "Published 1 post"
    end
  end

  describe "a new post saved as Scheduled" do
    test "with a time already past stays a draft and says so", ctx do
      s =
        save(new_post_socket(ctx.author), %{
          "title" => "Too late",
          "status" => "scheduled",
          "scheduled_at" => "2001-01-01T10:00"
        })

      [post] = by_title("Too late")
      assert post.status == "draft"
      refute s.assigns.flash["info"]
      assert s.assigns.flash["warning"] =~ "draft"
      assert s.assigns.flash["warning"] =~ "future"
      assert {:live, :redirect, %{to: to}} = s.redirected
      assert to =~ "/admin/posts/#{post.uuid}/edit"
    end

    test "without a time stays a draft and says so", ctx do
      s = save(new_post_socket(ctx.author), %{"title" => "No time", "status" => "scheduled"})

      assert [%{status: "draft"}] = by_title("No time")
      assert s.assigns.flash["warning"] =~ "draft"
    end

    test "with a time ahead is scheduled", ctx do
      s =
        save(new_post_socket(ctx.author), %{
          "title" => "Later",
          "status" => "scheduled",
          "scheduled_at" => "2999-01-01T10:00"
        })

      assert [%{status: "scheduled"} = post] = by_title("Later")
      assert s.assigns.flash["info"]
      assert ScheduledJobs.get_pending_job_for_resource("post", post.uuid)
    end
  end

  describe "the settings page" do
    setup ctx do
      unless PhoenixKitPosts in PhoenixKit.ModuleRegistry.all_modules() do
        :ok = PhoenixKit.ModuleRegistry.register(PhoenixKitPosts)
        on_exit(fn -> PhoenixKit.ModuleRegistry.unregister(PhoenixKitPosts) end)
      end

      {:ok, _} = Settings.update_setting("posts_enabled", "true")
      {:ok, _} = Settings.update_setting("posts_per_page", "20")
      {:ok, admin: socket(ctx.author, %{}, ["posts", "posts.settings"])}
    end

    test "refuses a number field that is not a whole number in range", ctx do
      for bad <- ["1e2", "abc", "0", "-5", "12.5", ""] do
        {:noreply, s} =
          Web.Settings.handle_event(
            "save",
            %{"settings" => %{"posts_per_page" => bad, "posts_max_tags" => "7"}},
            ctx.admin
          )

        assert s.assigns.flash["error"] =~ "Posts Per Page"
        assert Settings.get_setting("posts_per_page") == "20"
        # Nothing of a refused form is written.
        refute Settings.get_setting("posts_max_tags") == "7"
      end
    end

    test "a stored value that is not a number does not take the list page down", ctx do
      {:ok, _} = Settings.update_setting("posts_per_page", "abc")

      {:ok, s} = Web.Posts.mount(%{}, %{}, socket(ctx.author, %{}))

      assert s.assigns.per_page == 20
    end
  end

  # What `Web.Posts`' reloads read after a bulk action.
  defp list_assigns do
    %{
      filter_type: "all",
      filter_status: "all",
      filter_group: "all",
      filter_tag: "all",
      search_query: "",
      page: 1,
      per_page: 20
    }
  end
end
