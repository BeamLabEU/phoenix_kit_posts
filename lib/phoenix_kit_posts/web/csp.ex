defmodule PhoenixKitPosts.Web.CSP do
  @moduledoc """
  The module's one door to core's Content-Security-Policy support
  (`PhoenixKitWeb.CSP`).

  A host may run a policy that allows inline code by nonce only
  (`script-src 'self' 'nonce-…'`). The policy is the host's; the module only
  has to work under it. Two rules do that:

  1. **An inline `<style>` or `<script>` carries the page's nonce.** The
     module writes none of its own; the Leaf editor of a post's body
     (`Web.Edit`) renders one of each and takes the nonces as attributes of
     the live component:

         <.live_component
           module={Leaf}
           script_nonce={PhoenixKitPosts.Web.CSP.nonce(:script) || ""}
           style_nonce={PhoenixKitPosts.Web.CSP.nonce(:style)}
         />

     `script_nonce` is a string to Leaf, `""` for none; `style_nonce` is `nil`
     for none. Leaf before 0.13.5 has no `style_nonce`: through
     `<.live_component module={Leaf}>` it ignores it, without a warning, and
     puts `script_nonce` on the `<style>` too. **Only through that form**:
     the function component `<.leaf_editor style_nonce={…}>` declares its
     attributes and warns on Leaf before 0.13.5, which fails
     `--warnings-as-errors`.

  2. **No inline event handlers** (`onclick="…"`, `onerror="…"`): no nonce can
     cover an attribute. Use a `phx-` binding or `Phoenix.LiveView.JS`, or a
     hook in the module's own bundle.

  ## Where the nonces come from

  They are in the process that renders. The post editor is part of the first
  (dead) render, which core's plug covers, and its page is routed by core into
  its admin live session, which restores them after the socket connects. A host
  needs nothing of its own for the module's pages.

  ## Why a wrapper and not a direct call

  Core 3.10, this module's floor, has `PhoenixKitWeb.CSP` and is called
  directly. The wrapper stays as the one seam: it keeps the two Leaf rules
  above next to the code, and folds a blank nonce into `nil` so a caller can
  write `nonce(:script) || ""` without checking for `""` as well.

  `test/csp_inline_tags_test.exs` fails on an inline tag without the nonce, on
  a Leaf render without both attributes, and on any inline handler.
  """

  @type kind :: :script | :style

  @doc """
  The page's nonce for `kind`, or `nil` when the host set none.
  """
  @spec nonce(kind) :: String.t() | nil
  def nonce(kind) when kind in [:script, :style] do
    case PhoenixKitWeb.CSP.nonce(kind) do
      value when is_binary(value) and value != "" -> value
      _ -> nil
    end
  end
end
