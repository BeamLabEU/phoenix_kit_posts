defmodule PhoenixKitPosts.Integration.EditorMediaInsertTest do
  @moduledoc """
  Adding several images to a post's body at once. Leaf asks the host for
  media (`{:leaf_insert_request, …}`) only when the editor has an
  `upload_handler`; without one its image button opens a box for a single
  URL, and the media picker this module wires up was never reached.

  The LiveView is driven by its callbacks and its real template (no endpoint
  here), as in `EditorCSPTest`.
  """

  use PhoenixKitPosts.DataCase, async: false

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.Web

  setup do
    {:ok, user: user_fixture()}
  end

  defp new_post_socket(user) do
    scope = %Scope{
      user: user,
      authenticated?: true,
      cached_roles: MapSet.new(),
      cached_permissions: MapSet.new(["posts"])
    }

    socket = %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        flash: %{},
        phoenix_kit_current_scope: scope,
        phoenix_kit_current_user: user
      }
    }

    {:ok, socket} = Web.Edit.mount(%{}, %{}, socket)
    {:noreply, socket} = Web.Edit.handle_params(%{}, "http://localhost/admin/posts/new", socket)
    socket
  end

  defp leaf_tag(html) do
    [tag] = Regex.run(~r/<div[^>]*phx-hook="Leaf"[^>]*>/s, html)
    tag
  end

  test "the editor tells Leaf the host supplies media", %{user: user} do
    socket = new_post_socket(user)
    html = render_component(&Web.Edit.render/1, Map.delete(socket.assigns, :__changed__))

    assert leaf_tag(html) =~ ~s(data-has-upload="true")
  end

  test "Leaf's image button opens the picker for several files, and each is inserted",
       %{user: user} do
    socket = new_post_socket(user)

    {:noreply, socket} =
      Web.Edit.handle_info(
        {:leaf_insert_request, %{editor_id: "post-content-editor", type: :image}},
        socket
      )

    assert socket.assigns.show_media_selector
    assert socket.assigns.media_selector_mode == :multiple
    assert socket.assigns.inserting_media_type == :image

    uuids = for _ <- 1..3, do: Ecto.UUID.generate()
    {:noreply, socket} = Web.Edit.handle_info({:media_selected, uuids}, socket)

    refute socket.assigns.show_media_selector
    assert [{"insert-media", %{items: items}}] = pushed_events(socket)
    assert length(items) == 3
    assert Enum.all?(items, &(&1.type == :image and is_binary(&1.url)))
  end

  defp pushed_events(socket) do
    socket.private
    |> Map.get(:live_temp, %{})
    |> Map.get(:push_events, [])
    |> Enum.map(fn [event, payload] -> {event, payload} end)
  end
end
