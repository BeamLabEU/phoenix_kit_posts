defmodule PhoenixKitPosts.Integration.FormOwnershipTest do
  @moduledoc """
  What the post and group forms may NOT set, and what the group form keeps
  when a save is refused. Form params are client-supplied, and both changesets
  cast `user_uuid`.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.Web

  setup do
    {:ok, author: user_fixture(), other: user_fixture()}
  end

  defp socket(user, assigns) do
    scope = %Scope{
      user: user,
      authenticated?: true,
      cached_roles: MapSet.new(),
      cached_permissions: MapSet.new(["posts"])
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
end
