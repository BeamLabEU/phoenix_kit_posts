defmodule PhoenixKitPosts.Integration.TagsAndReactionsTest do
  @moduledoc """
  The counters that count rows: a tag's `usage_count`, a post's `like_count`
  and `dislike_count`. Each moves only when a row was really added or removed.
  """

  use PhoenixKitPosts.DataCase, async: true

  alias PhoenixKitPosts.{Post, PostDislike, PostLike, PostTag}

  setup do
    %{user: user_fixture()}
  end

  defp usage(name), do: Repo.get_by!(PostTag, name: name).usage_count
  defp reload(post), do: Repo.get!(Post, post.uuid)

  describe "add_tags_to_post/2" do
    test "counts a tag once per post, however often it is added", %{user: user} do
      post = post_fixture(user)

      for _ <- 1..3, do: {:ok, _} = PhoenixKitPosts.add_tags_to_post(post, ["elixir"])

      assert usage("elixir") == 1
    end

    test "counts once for two names that are the same tag", %{user: user} do
      post = post_fixture(user)

      {:ok, _} = PhoenixKitPosts.add_tags_to_post(post, ["Phoenix", "phoenix"])

      assert usage("Phoenix") == 1
    end

    test "skips a name with nothing to make a slug from", %{user: user} do
      post = post_fixture(user)

      assert {:ok, [%PostTag{name: "ok"}]} =
               PhoenixKitPosts.add_tags_to_post(post, ["___", "ok"])
    end
  end

  test "find_or_create_tag/1 refuses a name with no slug instead of raising" do
    assert {:error, %Ecto.Changeset{} = changeset} = PhoenixKitPosts.find_or_create_tag("!!!")
    assert changeset.errors[:slug]
  end

  describe "parse_hashtags/1" do
    test "reads a hashtag at the start of the text or after whitespace" do
      assert PhoenixKitPosts.parse_hashtags("#one two #three\n#four_4") ==
               ["one", "three", "four_4"]
    end

    test "leaves wiki-link headings and URL fragments alone" do
      text = "See [[Roadmap#Milestones]] and https://example.com/docs#install or a#b"
      assert PhoenixKitPosts.parse_hashtags(text) == []
    end

    test "reads hashtags in any script whole" do
      assert PhoenixKitPosts.parse_hashtags("#привет ja #töö") == ["привет", "töö"]
      assert PhoenixKitPosts.parse_hashtags("#हिन्दी") == ["हिन्दी"]
    end

    test "reads a hashtag in Markdown emphasis or parentheses, not a link's anchor" do
      assert PhoenixKitPosts.parse_hashtags("**#bold** (#aside) [top](#anchor)") ==
               ["bold", "aside"]
    end

    test "reads an underscore the editor escaped, and hashtags split by a comma" do
      assert PhoenixKitPosts.parse_hashtags(~S"#привет\_мир and #end\_") == ["привет_мир", "end_"]
      assert PhoenixKitPosts.parse_hashtags("#one,#two") == ["one", "two"]
    end
  end

  describe "likes" do
    test "a second like is refused and counted once", %{user: user} do
      post = post_fixture(user)

      assert {:ok, %PostLike{}} = PhoenixKitPosts.like_post(post.uuid, user.uuid)
      assert {:error, :already_liked} = PhoenixKitPosts.like_post(post.uuid, user.uuid)

      assert reload(post).like_count == 1
      assert Repo.aggregate(PostLike, :count) == 1
    end

    test "a second dislike is refused and counted once", %{user: user} do
      post = post_fixture(user)

      assert {:ok, %PostDislike{}} = PhoenixKitPosts.dislike_post(post.uuid, user.uuid)
      assert {:error, :already_disliked} = PhoenixKitPosts.dislike_post(post.uuid, user.uuid)

      assert reload(post).dislike_count == 1
    end

    test "duplicate rows left by an earlier double like can still be removed", %{user: user} do
      # No unique index backs the pair yet, so such rows can exist. `get_by`
      # raised on them, which made the like permanent.
      post = post_fixture(user, like_count: 2)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      for _ <- 1..2 do
        Repo.insert!(%PostLike{
          post_uuid: post.uuid,
          user_uuid: user.uuid,
          inserted_at: now,
          updated_at: now
        })
      end

      assert {:ok, %PostLike{}} = PhoenixKitPosts.unlike_post(post.uuid, user.uuid)
      assert reload(post).like_count == 0
      refute PhoenixKitPosts.post_liked_by?(post.uuid, user.uuid)

      assert {:error, :not_found} = PhoenixKitPosts.unlike_post(post.uuid, user.uuid)
    end

    test "a dislike replaces the like, and the other way round", %{user: user} do
      post = post_fixture(user)

      {:ok, _} = PhoenixKitPosts.like_post(post.uuid, user.uuid)
      {:ok, _} = PhoenixKitPosts.dislike_post(post.uuid, user.uuid)
      assert %{like_count: 0, dislike_count: 1} = reload(post)

      {:ok, _} = PhoenixKitPosts.like_post(post.uuid, user.uuid)
      assert %{like_count: 1, dislike_count: 0} = reload(post)

      assert {:ok, _} = PhoenixKitPosts.unlike_post(post.uuid, user.uuid)
      assert {:error, :not_found} = PhoenixKitPosts.undislike_post(post.uuid, user.uuid)
    end
  end
end
