defmodule PhoenixKitPosts.Integration.DeletePostTest do
  @moduledoc """
  What a deleted post leaves behind: no pending publish job, and no tag or
  group still counting it.
  """

  use PhoenixKitPosts.DataCase, async: true

  alias PhoenixKit.ScheduledJobs
  alias PhoenixKitPosts.{PostGroup, PostTag, ScheduledPostHandler}

  setup do
    %{user: user_fixture()}
  end

  test "cancels the post's pending publish job", %{user: user} do
    post = post_fixture(user)
    at = DateTime.utc_now() |> DateTime.add(3600) |> DateTime.truncate(:second)
    {:ok, scheduled} = PhoenixKitPosts.schedule_post(post, at)
    assert ScheduledJobs.get_pending_job_for_resource("post", post.uuid)

    assert {:ok, _} = PhoenixKitPosts.delete_post(scheduled)

    refute ScheduledJobs.get_pending_job_for_resource("post", post.uuid)
  end

  test "lowers the counters of the post's tags and groups", %{user: user} do
    post = post_fixture(user)
    other = post_fixture(user)
    {:ok, group} = PhoenixKitPosts.create_group(user.uuid, %{name: "Board"})

    for p <- [post, other] do
      {:ok, _} = PhoenixKitPosts.add_tags_to_post(p, ["elixir"])
      {:ok, _} = PhoenixKitPosts.add_post_to_group(p.uuid, group.uuid)
    end

    assert {:ok, _} = PhoenixKitPosts.delete_post(post)

    assert Repo.get_by!(PostTag, name: "elixir").usage_count == 1
    assert Repo.get!(PostGroup, group.uuid).post_count == 1
    assert_activity_count("post.deleted", post.uuid, 1)
  end

  test "the scheduled handler has nothing to retry for a post that is gone" do
    assert :ok = ScheduledPostHandler.execute(UUIDv7.generate(), %{})
  end
end
