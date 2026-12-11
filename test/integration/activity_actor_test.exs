defmodule PhoenixKitPosts.Integration.ActivityActorTest do
  @moduledoc """
  Who an activity entry names. `PhoenixKitWeb.Actor.opts/1` says not only who
  acts but who is really behind a borrowed session; both must reach the log.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  setup do
    {:ok, author: user_fixture(), admin: user_fixture()}
  end

  defp entry(action, resource_uuid) do
    Repo.one!(
      from(a in "phoenix_kit_activities",
        where: a.action == ^action and a.resource_uuid == type(^resource_uuid, Ecto.UUID),
        select: %{actor_uuid: type(a.actor_uuid, Ecto.UUID), metadata: a.metadata}
      )
    )
  end

  test "a delete in a session signed in to as the author names the real person", ctx do
    post = post_fixture(ctx.author)

    {:ok, _} =
      PhoenixKitPosts.delete_post(post,
        actor_uuid: ctx.author.uuid,
        impersonated_by_uuid: ctx.admin.uuid
      )

    logged = entry("post.deleted", post.uuid)
    assert logged.actor_uuid == ctx.author.uuid
    assert logged.metadata["impersonated_by_uuid"] == ctx.admin.uuid
  end

  test "a publish with no actor is the author's, and names nobody else", ctx do
    post = post_fixture(ctx.author)

    {:ok, _} = PhoenixKitPosts.publish_post(post)

    logged = entry("post.published", post.uuid)
    assert logged.actor_uuid == ctx.author.uuid
    refute Map.has_key?(logged.metadata, "impersonated_by_uuid")
  end

  test "a like is logged with the user who liked it", ctx do
    post = post_fixture(ctx.author, status: "public")

    {:ok, _} = PhoenixKitPosts.like_post(post.uuid, ctx.admin.uuid)

    assert entry("post.liked", post.uuid).actor_uuid == ctx.admin.uuid
  end
end
