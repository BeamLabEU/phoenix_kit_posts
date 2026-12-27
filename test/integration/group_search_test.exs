defmodule PhoenixKitPosts.Integration.GroupSearchTest do
  @moduledoc """
  The groups page's search box: by name or description, among the viewer's
  own groups.
  """

  use PhoenixKitPosts.DataCase, async: false

  @moduletag :capture_log

  alias PhoenixKitPosts.Web

  setup do
    user = user_fixture()
    other = user_fixture()

    {:ok, _} = PhoenixKitPosts.create_group(user.uuid, %{name: "Travel photos"})
    {:ok, _} = PhoenixKitPosts.create_group(user.uuid, %{name: "Work", description: "Отчёты"})
    {:ok, _} = PhoenixKitPosts.create_group(other.uuid, %{name: "Travel of another"})

    {:ok, user: user}
  end

  defp socket(user) do
    %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        flash: %{},
        current_user: user,
        search_query: "",
        groups: [],
        show: "mine",
        phoenix_kit_current_scope: nil
      }
    }
  end

  defp names(socket), do: socket.assigns.groups |> Enum.map(& &1.name) |> Enum.sort()

  defp search(user, query) do
    {:noreply, s} =
      Web.Groups.handle_event("search", %{"search" => %{"query" => query}}, socket(user))

    s
  end

  test "finds the viewer's own groups by name, in any case", ctx do
    assert names(search(ctx.user, "tRaVeL")) == ["Travel photos"]
  end

  test "finds by description", ctx do
    assert names(search(ctx.user, "отчёт")) == ["Work"]
  end

  test "nothing found is an empty list", ctx do
    assert names(search(ctx.user, "absent")) == []
  end

  test "a blank search and a cleared one list every own group", ctx do
    all = ["Travel photos", "Work"]
    assert names(search(ctx.user, "   ")) == all

    {:noreply, s} = Web.Groups.handle_event("clear_search", %{}, search(ctx.user, "work"))
    assert names(s) == all
  end

  # A form with `phx-change` but no `phx-submit` is submitted by the browser
  # on Enter: the page reloads and the search is lost.
  test "Enter in the search box searches too", ctx do
    html =
      ctx.user
      |> search("work")
      |> Map.fetch!(:assigns)
      |> Map.merge(%{loading: false, url_path: "/admin/posts/groups", current_locale: "en"})
      |> Web.Groups.render()
      |> Phoenix.LiveViewTest.rendered_to_string()

    assert html =~ ~r/<form[^>]*phx-submit="search"/
  end

  # Event params are client-supplied: the one clause this event had matched
  # only `%{"search" => %{"query" => binary}}`, and a query that was not a
  # string reached `String.trim/1` in the search filter.
  test "a search event with a malformed payload does not crash the page", ctx do
    for params <- [
          %{"search" => %{"query" => ["x"]}},
          %{"search" => %{"query" => %{"a" => "b"}}},
          %{"search" => "x"},
          %{"value" => "x"},
          %{}
        ] do
      assert {:noreply, _socket} = Web.Groups.handle_event("search", params, socket(ctx.user))
    end
  end
end
