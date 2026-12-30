defmodule PhoenixKitPosts.Integration.FormOwnershipTest do
  @moduledoc """
  What the post and group forms may NOT set, and what the group form keeps
  when a save is refused. Form params are client-supplied, and both changesets
  cast `user_uuid`.
  """

  use PhoenixKitPosts.DataCase, async: false

  import Phoenix.LiveViewTest, only: [render_component: 2]

  @moduletag :capture_log

  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.Web

  setup do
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

  test "a crafted save cannot put a post in another user's name", ctx do
    post = post_fixture(ctx.author)

    params = %{
      "title" => "Renamed",
      "type" => "post",
      "status" => "draft",
      "slug" => post.slug,
      "user_uuid" => ctx.other.uuid
    }

    {:noreply, _} =
      Web.Edit.handle_event(
        "save",
        %{"post" => params},
        socket(ctx.author, %{post: post, content: post.content, live_content: nil})
      )

    saved = PhoenixKitPosts.get_post(post.uuid)
    assert saved.title == "Renamed"
    assert saved.user_uuid == ctx.author.uuid
  end

  test "a crafted save cannot hand a group to another user", ctx do
    {:ok, group} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Mine"})

    params = %{
      "name" => "Renamed",
      "slug" => group.slug,
      "visibility" => "private",
      "user_uuid" => ctx.other.uuid
    }

    {:noreply, _} =
      Web.GroupEdit.handle_event(
        "save",
        %{"post_group" => params},
        socket(ctx.author, %{group: group})
      )

    saved = PhoenixKitPosts.get_group(group.uuid)
    assert saved.name == "Renamed"
    assert saved.user_uuid == ctx.author.uuid
  end

  test "a refused group save keeps the visibility that was chosen", ctx do
    {:ok, _taken} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Taken"})
    {:ok, group} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Mine"})

    # The slug collides with the author's other group, so the save is refused
    # and the form is drawn again from these params.
    params = %{"name" => "Mine", "slug" => "taken", "visibility" => "private"}

    {:noreply, s} =
      Web.GroupEdit.handle_event(
        "save",
        %{"post_group" => params},
        socket(ctx.author, %{group: group})
      )

    assert s.assigns.flash["error"]
    assert s.assigns.form[:visibility].value == "private"
  end

  # The load-time check stamps the assign, but every write event re-checks
  # too (AGENTS.md): a socket holding a record this user may not change
  # cannot save it, however it got there.
  test "a save event re-checks the post in the socket, not only the mount", ctx do
    post = post_fixture(ctx.other)

    params = %{
      "title" => "Renamed",
      "type" => "post",
      "status" => "draft",
      "slug" => post.slug
    }

    {:noreply, s} =
      Web.Edit.handle_event(
        "save",
        %{"post" => params},
        socket(ctx.author, %{post: post, content: post.content, live_content: nil})
      )

    assert s.assigns.flash["error"] =~ "permission"
    assert PhoenixKitPosts.get_post(post.uuid).title == post.title
  end

  test "a save event re-checks the group in the socket, not only the mount", ctx do
    {:ok, group} = PhoenixKitPosts.create_group(ctx.other.uuid, %{name: "Not mine"})

    params = %{"name" => "Renamed", "slug" => group.slug, "visibility" => "private"}

    {:noreply, s} =
      Web.GroupEdit.handle_event(
        "save",
        %{"post_group" => params},
        socket(ctx.author, %{group: group})
      )

    assert s.assigns.flash["error"] =~ "permission"
    assert PhoenixKitPosts.get_group(group.uuid).name == "Not mine"
  end

  # `Scope.can?/2` grants nothing on a disabled or unregistered module, so the
  # `posts.manage_all` tests need the module on.
  defp enable_module do
    unless PhoenixKitPosts in PhoenixKit.ModuleRegistry.all_modules() do
      :ok = PhoenixKit.ModuleRegistry.register(PhoenixKitPosts)
      on_exit(fn -> PhoenixKit.ModuleRegistry.unregister(PhoenixKitPosts) end)
    end

    {:ok, _} = PhoenixKit.Settings.update_setting("posts_enabled", "true")
    :ok
  end

  test "a posts.manage_all holder edits another user's group, which stays the owner's", ctx do
    enable_module()
    {:ok, group} = PhoenixKitPosts.create_group(ctx.other.uuid, %{name: "Not mine"})

    params = %{"name" => "Renamed", "slug" => group.slug, "visibility" => "public"}

    {:noreply, s} =
      Web.GroupEdit.handle_event(
        "save",
        %{"post_group" => params},
        socket(ctx.author, %{group: group}, ["posts", "posts.manage_all"])
      )

    assert s.assigns.flash["info"] =~ "updated"
    saved = PhoenixKitPosts.get_group(group.uuid)
    assert saved.name == "Renamed"
    assert saved.user_uuid == ctx.other.uuid

    # The feed names who changed it, not the owner.
    assert_activity_count("group.updated", group.uuid, 1)

    actor =
      Repo.one(
        from(a in "phoenix_kit_activities",
          where: a.action == "group.updated" and a.resource_uuid == type(^group.uuid, Ecto.UUID),
          select: type(a.actor_uuid, Ecto.UUID)
        )
      )

    assert actor == ctx.author.uuid
  end

  test "update_group/2 without an actor logs the owner; a refused update logs nothing", ctx do
    {:ok, group} = PhoenixKitPosts.create_group(ctx.other.uuid, %{name: "Mine"})

    {:error, _} = PhoenixKitPosts.update_group(group, %{name: ""})
    assert_activity_count("group.updated", group.uuid, 0)

    {:ok, _} = PhoenixKitPosts.update_group(group, %{name: "Mine too"})
    assert_activity_count("group.updated", group.uuid, 1)
  end

  # `PostGroup.changeset/2` casts the counter, the position and the cover as
  # well as the owner; the form offers none of them.
  test "a crafted group save changes only the fields the form has", ctx do
    {:ok, group} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Board"})

    params = %{
      "name" => "Renamed",
      "slug" => group.slug,
      "visibility" => "private",
      "post_count" => "9999",
      "position" => "7",
      "user_uuid" => ctx.other.uuid
    }

    {:noreply, s} =
      Web.GroupEdit.handle_event(
        "save",
        %{"post_group" => params},
        socket(ctx.author, %{group: group})
      )

    assert s.assigns.flash["info"] =~ "updated"
    saved = PhoenixKitPosts.get_group(group.uuid)
    assert saved.name == "Renamed"
    assert saved.is_public == false
    assert saved.post_count == group.post_count
    assert saved.position == group.position
    assert saved.user_uuid == ctx.author.uuid
  end

  test "the form speaks of the owner, not \"you\", on someone else's group", ctx do
    enable_module()
    {:ok, group} = PhoenixKitPosts.create_group(ctx.other.uuid, %{name: "Not mine"})
    {:ok, own} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Mine"})

    render = fn group ->
      {:noreply, s} =
        Web.GroupEdit.handle_params(
          %{"id" => group.uuid},
          "/admin/posts/groups/#{group.uuid}/edit",
          socket(ctx.author, %{project_title: "Test", group: nil, form: nil}, [
            "posts",
            "posts.manage_all"
          ])
        )

      s.assigns
      |> Map.merge(%{url_path: "/admin/posts/groups", current_locale: "en"})
      |> Web.GroupEdit.render()
      |> Phoenix.LiveViewTest.rendered_to_string()
    end

    theirs = render.(group)
    assert theirs =~ "Only visible to its owner and to people who can see everyone&#39;s posts"
    assert theirs =~ "unique among the owner&#39;s groups"
    refute theirs =~ "Only visible to you"
    refute theirs =~ "your group"

    mine = render.(own)
    assert mine =~ "Only visible to you and to people who can see everyone&#39;s posts"
    assert mine =~ "unique among your groups"
    refute mine =~ "its owner"
  end

  test "the edit form loads another user's group only for a posts.manage_all holder", ctx do
    enable_module()
    {:ok, group} = PhoenixKitPosts.create_group(ctx.other.uuid, %{name: "Not mine"})

    base = %{project_title: "Test", group: nil, form: nil}

    {:noreply, plain} =
      Web.GroupEdit.handle_params(
        %{"id" => group.uuid},
        "/admin/posts/groups/#{group.uuid}/edit",
        socket(ctx.author, base)
      )

    assert plain.assigns.flash["error"] =~ "permission"
    assert plain.assigns.form == nil

    {:noreply, admin} =
      Web.GroupEdit.handle_params(
        %{"id" => group.uuid},
        "/admin/posts/groups/#{group.uuid}/edit",
        socket(ctx.author, base, ["posts", "posts.manage_all"])
      )

    assert admin.assigns.group.uuid == group.uuid
    assert admin.assigns.form.params["name"] == "Not mine"
  end

  test "the editor's Groups card offers every group a posts.manage_all holder may add to", ctx do
    enable_module()
    {:ok, mine} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Mine"})
    {:ok, theirs} = PhoenixKitPosts.create_group(ctx.other.uuid, %{name: "Theirs"})

    plain = socket(ctx.author, %{}).assigns.phoenix_kit_current_scope

    admin =
      socket(ctx.author, %{}, ["posts", "posts.manage_all", "posts.view_all"]).assigns
      |> Map.fetch!(:phoenix_kit_current_scope)

    assert Enum.map(Web.Edit.editor_groups(plain), & &1.uuid) == [mine.uuid]

    assert Enum.map(Web.Edit.editor_groups(admin), & &1.uuid) == [mine.uuid, theirs.uuid]
  end

  test "the Groups card keeps the editor's own order and names the owner of the rest", ctx do
    enable_module()
    {:ok, _} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "News", position: 2})
    {:ok, _} = PhoenixKitPosts.create_group(ctx.author.uuid, %{name: "Zebra", position: 1})
    {:ok, _} = PhoenixKitPosts.create_group(ctx.other.uuid, %{name: "News"})

    render = fn permissions ->
      socket =
        socket(ctx.author, %{phoenix_kit_current_user: ctx.author}, permissions)

      {:ok, socket} = Web.Edit.mount(%{}, %{}, socket)
      {:noreply, socket} = Web.Edit.handle_params(%{}, "/admin/posts/new", socket)

      html = render_component(&Web.Edit.render/1, Map.delete(socket.assigns, :__changed__))

      {Enum.map(socket.assigns.user_groups, &{&1.name, &1.user_uuid}), html}
    end

    {author, other} = {ctx.author.uuid, ctx.other.uuid}

    {groups, html} = render.(["posts"])
    assert groups == [{"Zebra", author}, {"News", author}]
    refute html =~ ctx.other.email

    {groups, html} = render.(["posts", "posts.manage_all", "posts.view_all"])
    assert groups == [{"Zebra", author}, {"News", author}, {"News", other}]
    assert html =~ "by #{ctx.other.email}"
    refute html =~ "by #{ctx.author.email}"

    # Without `posts.view_all` the owner is named, but not by email.
    {_groups, html} = render.(["posts", "posts.manage_all"])
    refute html =~ ctx.other.email
  end
end
