defmodule PhoenixKitPosts.Integration.EditorCSPTest do
  @moduledoc """
  The post editor on a host with a nonce Content-Security-Policy: the inline
  `<style>` and `<script>` Leaf renders carry the page's nonces. Leaf is part of
  the first (dead) render here, so both ways the nonces reach a process are
  checked: the plug's `put_nonces/1` and the live session's `on_mount`.

  Two different nonces, so each is seen to reach its own tag. The LiveView is
  driven by its callbacks and its real template (no endpoint here). Not async:
  `csp_nonce_assign_key` is the application environment.
  """

  use PhoenixKitPosts.DataCase, async: false

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitPosts.Web

  # `PhoenixKitWeb.CSP` is newer than the module's core floor, and Leaf's
  # `style_nonce` newer than its Leaf floor: the tests that need them are
  # skipped, visibly, where they are missing.
  @compile {:no_warn_undefined, PhoenixKitWeb.CSP}
  @core_csp? Code.ensure_loaded?(PhoenixKitWeb.CSP)
  @leaf_style_nonce? Code.ensure_loaded?(Leaf) and
                       :style_nonce in Enum.map(
                         Leaf.__components__().leaf_editor.attrs,
                         & &1.name
                       )
  @missing Enum.filter(
             [
               !@core_csp? && "the installed core has no PhoenixKitWeb.CSP",
               !@leaf_style_nonce? && "the installed Leaf has no style_nonce"
             ],
             & &1
           )

  setup do
    previous = Application.fetch_env(:phoenix_kit, :csp_nonce_assign_key)

    Application.put_env(:phoenix_kit, :csp_nonce_assign_key, %{
      script: :script_nonce,
      style: :style_nonce
    })

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:phoenix_kit, :csp_nonce_assign_key, value)
        :error -> Application.delete_env(:phoenix_kit, :csp_nonce_assign_key)
      end
    end)

    {:ok, user: user_fixture()}
  end

  # What the host's own plug does.
  defp conn_with_nonces do
    Plug.Test.conn(:get, "/")
    |> Plug.Conn.assign(:script_nonce, "script-n0nce")
    |> Plug.Conn.assign(:style_nonce, "style-n0nce")
  end

  # The new-post page as LiveView renders it: `mount`, `handle_params`, template.
  defp render_editor(user) do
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

    render_component(&Web.Edit.render/1, Map.delete(socket.assigns, :__changed__))
  end

  # Every inline tag of the page. The module writes none, so these are Leaf's.
  defp inline_tags(html) do
    ~r/<(?:style|script)\b[^>]*>/ |> Regex.scan(html) |> List.flatten() |> Enum.sort()
  end

  # Leaf's opening tag, for the attributes the render hands it.
  defp leaf_tag(html) do
    [tag] = Regex.run(~r/<div[^>]*phx-hook="Leaf"[^>]*>/s, html)
    tag
  end

  describe "with the host's nonces" do
    if @missing != [] do
      @describetag skip: Enum.join(@missing, "; ")
    end

    @nonced [~s(<script nonce="script-n0nce">), ~s(<style nonce="style-n0nce">)]

    test "the dead render carries them", %{user: user} do
      PhoenixKitWeb.CSP.put_nonces(conn_with_nonces())
      html = render_editor(user)

      assert inline_tags(html) == @nonced
      # Leaf's `style="…"` attributes, which such a policy blocks, moved aside.
      assert leaf_tag(html) =~ "data-leaf-style="
      refute leaf_tag(html) =~ ~r/\sstyle="/
    end

    test "the editor carries them after the live session mount hook restores them", %{user: user} do
      session = PhoenixKitWeb.CSP.live_session(conn_with_nonces())

      {:cont, _} =
        PhoenixKitWeb.CSP.on_mount(:default, %{}, session, %Phoenix.LiveView.Socket{})

      assert inline_tags(render_editor(user)) == @nonced
    end
  end

  # The page's live session hands the nonces over, and this is what restores
  # them in the connected process.
  if not @core_csp?, do: @tag(skip: "the installed core has no PhoenixKitWeb.CSP")

  test "the page restores the nonces with core's on_mount" do
    ids = Enum.map(Web.Edit.__live__().lifecycle.mount, & &1.id)
    assert {PhoenixKitWeb.CSP, :default} in ids
  end

  test "without a nonce the editor renders as before", %{user: user} do
    Application.delete_env(:phoenix_kit, :csp_nonce_assign_key)
    html = render_editor(user)

    assert inline_tags(html) == [~s(<script nonce="">), ~s(<style nonce="">)]
    refute leaf_tag(html) =~ "data-leaf-style="
    assert leaf_tag(html) =~ ~r/\sstyle="/
    # What the editor is configured with reaches it.
    assert leaf_tag(html) =~ ~s(id="post-content-editor")
    assert leaf_tag(html) =~ ~s(data-wikilinks-resolve="true")
    assert leaf_tag(html) =~ ~s(data-wikilinks-follow="modifier")
  end
end
