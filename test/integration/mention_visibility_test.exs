defmodule PhoenixKitPosts.Integration.MentionVisibilityTest do
  @moduledoc """
  `PhoenixKitPosts.visible_resource_uuids/2`: which posts a person may open,
  asked by core's `PhoenixKit.Mentions` before it tells someone they were
  mentioned in a comment on a post (and before it quotes the comment).
  Without it core could not tell, and pinged people who cannot open the
  post. The person's roles are real rows: the callback reads them fresh.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  alias PhoenixKit.Settings
  alias PhoenixKit.Users.{Permissions, Roles}

  setup do
    unless PhoenixKitPosts in PhoenixKit.ModuleRegistry.all_modules() do
      :ok = PhoenixKit.ModuleRegistry.register(PhoenixKitPosts)
      on_exit(fn -> PhoenixKit.ModuleRegistry.unregister(PhoenixKitPosts) end)
    end

    {:ok, _} = Settings.update_setting("posts_enabled", "true")

    author = user_with(["posts"])
    draft = post_fixture(author, %{status: "draft"})
    public = post_fixture(author, %{status: "public"})

    {:ok, author: author, draft: draft, public: public}
  end

  defp user_with(keys) do
    user = user_fixture()
    give_role(user, keys)
    user
  end

  defp give_role(user, keys) do
    {:ok, role} =
      Roles.create_role(%{name: "Role-#{System.unique_integer([:positive])}", description: "t"})

    for key <- keys, do: {:ok, _} = Permissions.grant_permission(role.uuid, key, nil)
    {:ok, _} = Roles.assign_role(user, role.name)
  end

  defp visible(user, posts),
    do: PhoenixKitPosts.visible_resource_uuids(Enum.map(posts, & &1.uuid), user_uuid: user.uuid)

  test "the author sees their own draft and their public post", ctx do
    assert Enum.sort(visible(ctx.author, [ctx.draft, ctx.public])) ==
             Enum.sort([ctx.draft.uuid, ctx.public.uuid])
  end

  test "another posts user sees the public post, not the draft", ctx do
    assert visible(user_with(["posts"]), [ctx.draft, ctx.public]) == [ctx.public.uuid]
  end

  test "posts.view_all sees the draft too", ctx do
    viewer = user_with(["posts", "posts.view_all"])
    assert length(visible(viewer, [ctx.draft, ctx.public])) == 2
  end

  test "someone without the posts key sees nothing, not even the public post", ctx do
    assert visible(user_with([]), [ctx.draft, ctx.public]) == []
  end

  test "a person is judged on every role they hold, not on their default one", ctx do
    {:ok, _} = Settings.update_boolean_setting("role_switcher_enabled", true)

    # Either order of the two roles: only one of them is the default.
    for {first, second} <- [{["posts"], []}, {[], ["posts"]}] do
      viewer = user_with(first)
      give_role(viewer, second)
      assert visible(viewer, [ctx.public]) == [ctx.public.uuid]
    end
  end

  test "a deactivated account sees nothing", ctx do
    ctx.author |> Ecto.Changeset.change(is_active: false) |> Repo.update!()
    assert visible(ctx.author, [ctx.public]) == []
  end

  test "nothing with the module off", ctx do
    {:ok, _} = Settings.update_setting("posts_enabled", "false")
    assert visible(ctx.author, [ctx.public]) == []
  end

  test "nothing for no person, an unknown one, or ids that are not uuids", ctx do
    assert PhoenixKitPosts.visible_resource_uuids([ctx.public.uuid], []) == []

    assert PhoenixKitPosts.visible_resource_uuids([ctx.public.uuid],
             user_uuid: Ecto.UUID.generate()
           ) == []

    assert PhoenixKitPosts.visible_resource_uuids(["nope", nil, ctx.public.uuid],
             user_uuid: ctx.author.uuid
           ) == [ctx.public.uuid]
  end

  test "core's mention check gets the same answer through the post handler", ctx do
    outsider = user_with([])
    reader = user_with(["posts"])
    uuids = [ctx.draft.uuid, ctx.public.uuid]

    assert PhoenixKit.Mentions.visible("post", uuids, user_uuid: reader.uuid) == [ctx.public.uuid]
    assert PhoenixKit.Mentions.visible("post", uuids, user_uuid: outsider.uuid) == []
  end
end
