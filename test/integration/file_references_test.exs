defmodule PhoenixKitPosts.FileReferencesTest do
  @moduledoc """
  The file references this module hands to core's orphan-file check
  (`PhoenixKitPosts.FileReferences`): the right tables, SQL that runs, and the very SQL
  core's own built-in list holds for them, so moving the check changes nothing.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias Ecto.Query.DynamicExpr
  alias PhoenixKit.Migrations.ModuleOwnedTables
  alias PhoenixKit.Modules.Storage
  alias PhoenixKit.Modules.Storage.File, as: StorageFile
  alias PhoenixKitPosts.FileReferences
  alias PhoenixKitPosts.Grid
  alias PhoenixKitPosts.Test.Repo

  @moduletag :integration

  @tables [
    "phoenix_kit_post_groups",
    "phoenix_kit_post_media",
    "phoenix_kit_posts"
  ]

  setup do
    :ok = Sandbox.checkout(Repo)
  end

  defp sql(condition) do
    query = from(f in StorageFile, where: ^condition)
    SQL.to_sql(:all, Repo, query)
  end

  test "names the tables of this module that hold a file reference, and only those" do
    pairs = FileReferences.pairs()

    assert pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() == @tables

    assert Enum.all?(pairs, fn {table, condition} ->
             is_binary(table) and match?(%DynamicExpr{}, condition)
           end)
  end

  test "PhoenixKitPosts.file_references/0 is the same list" do
    assert PhoenixKitPosts.file_references() == FileReferences.pairs()
  end

  test "leaves out no table core's built-in list checks for this module" do
    mine = Enum.map(FileReferences.pairs(), &elem(&1, 0))

    for {table, _condition} <- Storage.builtin_file_references(),
        ModuleOwnedTables.owner(table) == :phoenix_kit_posts or table in @tables do
      assert table in mine, "core checks #{table} and this module's list does not"
    end
  end

  test "each table's first pair renders the same SQL as core's built-in one" do
    builtin = Map.new(Storage.builtin_file_references())

    for {table, condition} <- Enum.uniq_by(FileReferences.pairs(), &elem(&1, 0)) do
      assert sql(condition) == sql(Map.fetch!(builtin, table)), "SQL differs for #{table}"
    end
  end

  describe "a file used only in a post body" do
    # The orphan check's question for one file uuid, asked of every pair:
    # each pair is "this table does not reference the file", so a pair that
    # leaves the file out of the result means the file is in use.
    defp referenced?(file_uuid) do
      Enum.any?(FileReferences.pairs(), fn {_table, condition} ->
        query =
          from(f in fragment("SELECT ?::uuid AS uuid", ^Ecto.UUID.dump!(file_uuid)),
            where: ^condition,
            select: count()
          )

        Repo.one(query) == 0
      end)
    end

    defp post_with_content(content) do
      user = PhoenixKitPosts.DataCase.user_fixture()
      PhoenixKitPosts.DataCase.post_fixture(user, content: content)
    end

    test "is in use while the body holds its signed URL" do
      file_uuid = UUIDv7.generate()
      other_uuid = UUIDv7.generate()

      post_with_content(
        "Look:\n\n![photo](/phoenix_kit/en/file/#{file_uuid}/original/abc123?v=1)"
      )

      assert referenced?(file_uuid)
      refute referenced?(other_uuid)
    end

    test "is in use while a grid in the body holds it" do
      file_uuid = UUIDv7.generate()
      by_hand = UUIDv7.generate()
      post_with_content(Grid.markup([%{file_uuid: file_uuid, alt: "a"}]))

      post_with_content(
        ~s(<Grid>\n<Image alt="b" file_uuid = "#{String.upcase(by_hand)}"/>\n</Grid>)
      )

      assert referenced?(file_uuid)
      assert referenced?(by_hand)
      refute referenced?(UUIDv7.generate())
    end

    test "a uuid that only appears as plain text is not a reference" do
      file_uuid = UUIDv7.generate()
      post_with_content("The id is #{file_uuid}, written out.")

      refute referenced?(file_uuid)
    end
  end

  test "each condition runs against the database" do
    for {table, condition} <- FileReferences.pairs() do
      query = from(f in StorageFile, where: ^condition, select: count(f.uuid))
      assert is_integer(Repo.one(query)), "#{table} did not run"
    end
  end
end
