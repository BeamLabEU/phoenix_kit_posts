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

  alias PhoenixKit.Modules.Storage.File, as: StorageFile
  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.Test.Repo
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
    assert leaf_tag(html) =~ ~s(data-preserve-tags="grid,image")
  end

  test "Leaf's image button opens the picker for several files; several images become one grid",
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

    uuids = for i <- 1..3, do: file_fixture(user, "red-door-#{i}.jpg", "image")
    {:noreply, socket} = Web.Edit.handle_info({:media_selected, uuids}, socket)

    refute socket.assigns.show_media_selector
    refute socket.assigns.inserting_media_type
    assert pushed_events(socket) == []

    # Several images go in side by side: one <Grid>, through Leaf's command.
    assert_received {:phoenix, :send_update, {{Leaf, "post-content-editor"}, update}}
    assert update.action == :insert_markdown
    assert update.text =~ ~r/\A\n<Grid columns="3" gap="1rem">\n/
    for uuid <- uuids, do: assert(update.text =~ ~s(<Image file_uuid="#{uuid}" alt="red door ))
  end

  test "a grid takes only the images among the files picked", %{user: user} do
    socket = image_request(user)
    images = for i <- 1..2, do: file_fixture(user, "photo-#{i}.png", "image")
    pdf = file_fixture(user, "notes.pdf", "document")

    {:noreply, _socket} =
      Web.Edit.handle_info({:media_selected, [hd(images), pdf | tl(images)]}, socket)

    assert_received {:phoenix, :send_update, {{Leaf, _}, %{text: text}}}
    assert text =~ ~s(<Grid columns="2")
    assert length(Regex.scan(~r/<Image /, text)) == 2
    refute text =~ pdf
  end

  test "one image goes in on its own, as before", %{user: user} do
    socket = image_request(user)
    image = file_fixture(user, "one.jpg", "image")
    pdf = file_fixture(user, "notes.pdf", "document")

    {:noreply, socket} = Web.Edit.handle_info({:media_selected, [image, pdf]}, socket)

    refute_received {:phoenix, :send_update, _}
    assert [{"insert-media", %{items: [%{type: :image}]}}] = pushed_events(socket)
  end

  test "several videos still go in one by one", %{user: user} do
    socket = new_post_socket(user)

    {:noreply, socket} =
      Web.Edit.handle_info(
        {:leaf_insert_request, %{editor_id: "post-content-editor", type: :video}},
        socket
      )

    uuids = for i <- 1..2, do: file_fixture(user, "clip-#{i}.mp4", "video")
    {:noreply, socket} = Web.Edit.handle_info({:media_selected, uuids}, socket)

    refute_received {:phoenix, :send_update, _}
    assert [{"insert-media", %{items: items}}] = pushed_events(socket)
    assert length(items) == 2
  end

  defp image_request(user) do
    {:noreply, socket} =
      Web.Edit.handle_info(
        {:leaf_insert_request, %{editor_id: "post-content-editor", type: :image}},
        new_post_socket(user)
      )

    socket
  end

  defp file_fixture(user, name, type) do
    ext = Path.extname(name) |> String.trim_leading(".")
    mime = %{"image" => "image/#{ext}", "video" => "video/mp4", "document" => "application/pdf"}

    %StorageFile{
      original_file_name: name,
      file_name: name,
      file_path: "test/#{Ecto.UUID.generate()}/#{name}",
      mime_type: mime[type],
      file_type: type,
      ext: ext,
      file_checksum: Ecto.UUID.generate(),
      user_file_checksum: Ecto.UUID.generate(),
      size: 1024,
      status: "active",
      user_uuid: user.uuid
    }
    |> Repo.insert!()
    |> Map.fetch!(:uuid)
  end

  defp pushed_events(socket) do
    socket.private
    |> Map.get(:live_temp, %{})
    |> Map.get(:push_events, [])
    |> Enum.map(fn [event, payload] -> {event, payload} end)
  end
end
