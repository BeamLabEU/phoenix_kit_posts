defmodule PhoenixKitPosts.Integration.CreateAttrsTest do
  @moduledoc """
  `create_post/2` and `create_group/2` add the owner to the caller's attrs.
  Code passes atom keys and forms string keys; both must work, since
  `Ecto.Changeset.cast/3` raises on a map that mixes the two.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  setup do
    {:ok, user: user_fixture(), other: user_fixture()}
  end

  test "create_post/2 takes atom keys, as its documentation shows", ctx do
    assert {:ok, post} =
             PhoenixKitPosts.create_post(ctx.user.uuid, %{
               title: "Test",
               content: "Content",
               type: "post"
             })

    assert post.title == "Test"
    assert post.user_uuid == ctx.user.uuid

    assert {:error, %Ecto.Changeset{}} =
             PhoenixKitPosts.create_post(ctx.user.uuid, %{title: "", content: ""})
  end

  test "create_post/2 takes string keys", ctx do
    assert {:ok, post} =
             PhoenixKitPosts.create_post(ctx.user.uuid, %{
               "title" => "Test",
               "content" => "Content",
               "type" => "post"
             })

    assert post.user_uuid == ctx.user.uuid
  end

  test "create_group/2 takes either", ctx do
    assert {:ok, a} = PhoenixKitPosts.create_group(ctx.user.uuid, %{name: "Atoms"})
    assert {:ok, b} = PhoenixKitPosts.create_group(ctx.user.uuid, %{"name" => "Strings"})
    assert a.user_uuid == ctx.user.uuid
    assert b.user_uuid == ctx.user.uuid
  end

  test "an owner in the attrs never wins over the one given", ctx do
    for attrs <- [%{user_uuid: ctx.other.uuid}, %{"user_uuid" => ctx.other.uuid}] do
      name = "Group #{System.unique_integer([:positive])}"

      {:ok, group} =
        PhoenixKitPosts.create_group(ctx.user.uuid, Map.merge(attrs, name_attr(attrs, name)))

      assert group.user_uuid == ctx.user.uuid
    end
  end

  defp name_attr(%{user_uuid: _}, name), do: %{name: name}
  defp name_attr(_attrs, name), do: %{"name" => name}
end
