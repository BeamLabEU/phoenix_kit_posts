defmodule PhoenixKitPosts.CSPInlineTagsTest do
  @moduledoc """
  The pages of this module work under a host Content-Security-Policy that allows inline code
  by nonce only (`script-src 'self' 'nonce-…'`): an inline `<style>` / `<script>` must carry
  the page's nonce, and there is no inline event handler at all (no nonce can cover an
  attribute; a `phx-` binding or a hook in the module's bundle does that work).

  The module writes no inline tag and no handler of its own. The post editor is Leaf, which
  renders an inline `<style>` and `<script>`, so its render is given both nonces. This test
  keeps it that way.

  Source checks only; what the rendered editor carries is
  `PhoenixKitPosts.Integration.EditorCSPTest`.

  Modelled on core's `test/phoenix_kit_web/csp_inline_tags_test.exs`.
  """
  use ExUnit.Case, async: true

  @doc_heredoc ~r/@(?:moduledoc|doc|typedoc|shortdoc)\s+(?:~[sS])?"""\n.*?\n\s*"""/s

  @bundles ["priv/static/assets/phoenix_kit_posts.js"]

  # The opening tag of a component that may render Leaf, up to its own `>`: a value in `{…}`
  # (braces nested) or in quotes may hold a `>`, and a render with an inner block must not
  # borrow the attributes of what is inside it.
  @component_tag ~r/<(?:\.live_component|(?:Leaf)?\.leaf_editor)(?![\w.])(?:(\{(?:[^{}]++|(?1))*+\})|"[^"]*+"|[^>{}"])*+>/

  @leaf_mention ~r/\smodule\s*=\s*\{\s*Leaf\s*\}|<(?:Leaf)?\.leaf_editor(?![\w.])/

  @tag_opening ~r/<(script|style)\b[^>]*>/s

  # Exempt: a colocated hook (`<script :type={Phoenix.LiveView.ColocatedHook}>`) is taken out
  # of the template by the compiler and is never rendered as an inline tag.
  test "no inline <script> or <style> in lib/ is written without a nonce" do
    offenders =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          {opening, number} <- tag_openings(path),
          not String.contains?(opening, "src="),
          not String.contains?(opening, "ColocatedHook"),
          not (opening =~ "CSP.nonce("),
          do: "#{path}:#{number}"

    assert offenders == [],
           "inline tags without a nonce (feature-detect `PhoenixKitWeb.CSP.nonce/1`, " <>
             "see AGENTS.md, \"Content-Security-Policy\"):\n" <> Enum.join(offenders, "\n")
  end

  # Leaf renders an inline `<style>` and `<script>` of its own, which the check above cannot
  # see (they are in the dependency): each render of it hands over both nonces.
  test "every Leaf editor rendered in lib/ is given both nonces" do
    renders =
      Enum.flat_map(Path.wildcard("lib/**/*.{ex,heex}"), fn path ->
        source = path |> File.read!() |> markup_source()
        tags = leaf_renders(source)

        assert length(tags) == length(Regex.scan(@leaf_mention, source)),
               "could not inspect every Leaf render in #{path}"

        Enum.map(tags, &{path, &1})
      end)

    assert renders != [], "no Leaf render found: the pattern no longer matches the sources"

    offenders = for {path, tag} <- renders, not both_nonces?(tag), do: path

    assert offenders == [],
           "Leaf without `script_nonce` and `style_nonce`: " <> inspect(offenders)
  end

  test "the Leaf pattern matches what it is meant to" do
    assert [_] = leaf_renders(~s(<.live_component\n  id="a"\n  module={Leaf}\n/>))
    assert [_] = leaf_renders(~s(<.leaf_editor id="a" />))
    assert [_] = leaf_renders(~s(<Leaf.leaf_editor id="a" />))
    assert [] = leaf_renders(~s(<.live_component module={Other} id="a" />))
    assert [] = leaf_renders(~s(<.live_component module={Other} id="leaf_editor" />))
    assert [] = leaf_renders(~s(<.live_component module={Other} />\n<p module={Leaf} />))

    # A `>` inside a value does not end the tag.
    assert [tag] =
             leaf_renders(~s|<.live_component a={fn x -> %{y: x} end} b=">" module={Leaf} />|)

    assert String.ends_with?(tag, "module={Leaf} />")
  end

  # A render with an inner block ends at its own `>`, whatever the elements inside carry.
  test "only the render's own attributes count" do
    nonces =
      "script_nonce={PhoenixKitPosts.Web.CSP.nonce(:script)} " <>
        "style_nonce={PhoenixKitPosts.Web.CSP.nonce(:style)}"

    block = "<.live_component module={Leaf}>\n  <x #{nonces} />\n</.live_component>"

    assert [tag] = leaf_renders(block)
    refute both_nonces?(tag)
    assert [tag] = leaf_renders("<.live_component module={Leaf} #{nonces}>x</.live_component>")
    assert both_nonces?(tag)
  end

  # `nonce={…}` is HEEx. In a plain string it is rendered as written, a literal attribute
  # the browser cannot match.
  test "a `nonce={…}` attribute in an .ex file sits inside a ~H template" do
    offenders =
      for path <- Path.wildcard("lib/**/*.ex"),
          lines = path |> File.read!() |> code_lines(),
          {line, number} <- lines,
          line =~ "nonce={PhoenixKitPosts.Web.CSP",
          not in_heex?(lines, number),
          do: "#{path}:#{number}"

    assert offenders == [], Enum.join(offenders, "\n")
  end

  # Only the helper names core's module: it is newer than the core floor, and a direct call
  # anywhere else would not compile against the floor.
  test "PhoenixKitWeb.CSP is called through the feature-detecting helper only" do
    offenders =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          path != "lib/phoenix_kit_posts/web/csp.ex",
          {line, number} <- path |> File.read!() |> code_lines(),
          not (line =~ ~r/^\s*#/),
          line =~ ~r/PhoenixKitWeb\.CSP\.[a-z_]+\(/ or
            line =~ ~r/on_mount\(?\s*PhoenixKitWeb\.CSP\b/,
          do: "#{path}:#{number}"

    assert offenders == [], Enum.join(offenders, "\n")
  end

  describe "PhoenixKitPosts.Web.CSP" do
    alias PhoenixKitPosts.Web.CSP

    # The core floor has no `PhoenixKitWeb.CSP`: no nonce, no attribute, no crash. A core
    # that has it answers the nonce of the current page, and none outside one.
    test "nonce/1 answers nil when no page nonce is set, on either core" do
      assert CSP.nonce(:style) == nil
      assert CSP.nonce(:script) == nil
    end
  end

  # `onclick="…"`, `onclick='…'`, `onclick={…}`, and the same with spaces around `=` for the
  # events a browser knows (a bare `on\w+ =` would also match Elixir like `only = "x"`).
  @events ~w(click dblclick change input submit reset invalid select focus blur focusin focusout
             keydown keyup keypress load error scroll wheel resize toggle contextmenu copy cut
             paste drop) ++
            ~w(mousedown mouseup mouseover mouseout mousemove mouseenter mouseleave) ++
            ~w(touchstart touchend touchmove pointerdown pointerup pointermove) ++
            ~w(dragstart dragend dragover dragenter dragleave animationend transitionend)
  @handler Regex.compile!(
             "\\son(?!ly=)[a-z]+=[\"'{]|\\son(?:#{Enum.join(@events, "|")})\\s*=\\s*[\"'{]"
           )
  @js_url ~r/\b(?:href|src|action|formaction)\s*=\s*["'{]\s*["']?\s*javascript:/i

  test "no markup in lib/ carries an inline event handler" do
    offenders =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          {line, number} <- path |> File.read!() |> code_lines(),
          not (line =~ ~r/^\s*(#|iex>|\.\.\.>)/),
          line =~ @handler or line =~ @js_url,
          do: "#{path}:#{number}"

    assert offenders == [],
           "inline handlers (no nonce covers them; use a `phx-` binding or a hook in the " <>
             "module's bundle):\n" <> Enum.join(offenders, "\n")
  end

  test "the handler pattern matches what it is meant to" do
    assert ~s[<ul onclick="x()">] =~ @handler
    assert ~s(<div onclick={@x}>) =~ @handler
    assert ~s(<img onerror = 'x'>) =~ @handler
    assert ~s[<a href="javascript:void(0)">] =~ @js_url
    refute ~s(<button phx-click="go">) =~ @handler
    refute ~s(<.table only={@only}>) =~ @handler
    refute ~s(only = "x") =~ @handler
  end

  test "the bundle builds no markup with an inline event handler" do
    offenders =
      for {path, line, number} <- bundle_lines(),
          line =~ ~r/\son[a-z]+=\\?["']/ or line =~ ~r/javascript:/i,
          do: "#{path}:#{number}"

    assert offenders == [], Enum.join(offenders, "\n")
  end

  # A `<style>` / `<script>` the bundle creates is checked against the page's policy like any
  # other: it is stamped with the page's nonce (core's `PhoenixKitInternals.adoptStyle`, when
  # there) before it is inserted, and never written as a string for `innerHTML`. No `eval`
  # either: `script-src` without 'unsafe-eval' blocks it.
  test "the bundle creates no unstamped <style>/<script>, and evaluates no strings" do
    lines = bundle_lines()

    offenders =
      for {{path, line, number}, index} <- Enum.with_index(lines),
          next = lines |> Enum.slice(index + 1, 6) |> Enum.map(&elem(&1, 1)),
          problem = bundle_problem(line, next),
          do: "#{path}:#{number} #{problem}"

    assert offenders == [], Enum.join(offenders, "\n")
  end

  defp bundle_problem(line, next_lines) do
    cond do
      line =~ ~r/createElement\(["'](?:style|script)["']\)/ and
          not Enum.any?(next_lines, &(&1 =~ "adoptStyle")) ->
        "creates a <style>/<script> that is not stamped in the next lines"

      line =~ ~r/["'`]<(?:style|script)\b/ ->
        "builds a <style>/<script> tag as a string"

      line =~ ~r/\beval\(|new Function\(/ ->
        "evaluates a string"

      true ->
        nil
    end
  end

  test "the scanned bundle is the only JavaScript the module ships" do
    assert Enum.sort(Path.wildcard("{lib,priv}/**/*.{js,ts}")) == Enum.sort(@bundles)
  end

  defp leaf_renders(source) do
    for [tag | _] <- Regex.scan(@component_tag, source),
        Regex.match?(@leaf_mention, tag),
        do: tag
  end

  defp both_nonces?(tag) do
    tag =~ ~r/\sscript_nonce=\{[^\n]*CSP\.nonce\(:script\)/ and
      tag =~ ~r/\sstyle_nonce=\{[^\n]*CSP\.nonce\(:style\)/
  end

  # The nearest heredoc opener above the line is a `~H`.
  defp in_heex?(lines, number) do
    lines
    |> Enum.take(number - 1)
    |> Enum.reverse()
    |> Enum.find(fn {line, _} -> line =~ ~s(""") end)
    |> case do
      {opener, _} -> opener =~ ~s(~H""")
      nil -> false
    end
  end

  # The bundles' lines without their comment lines.
  defp bundle_lines do
    for path <- @bundles,
        {line, number} <- path |> File.read!() |> String.split("\n") |> Enum.with_index(1),
        not (line =~ ~r{^\s*(//|\*|/\*)}),
        do: {path, line, number}
  end

  # Every opening `<script …>` / `<style …>` of the file with the line it starts on.
  defp tag_openings(path) do
    source = path |> File.read!() |> markup_source()

    for [{start, length}] <- Regex.scan(@tag_opening, source, return: :index, capture: :first) do
      line = source |> binary_part(0, start) |> String.split("\n") |> length()
      {binary_part(source, start, length), line}
    end
  end

  # The source with what is not markup blanked, line numbers kept: documentation, HEEx
  # comments and Elixir comment lines (a tag there is prose).
  defp markup_source(source) do
    blank = fn text -> String.replace(text, ~r/[^\n]/, "") end

    source
    |> then(&Regex.replace(@doc_heredoc, &1, blank))
    |> then(&Regex.replace(~r/<%!--.*?--%>/s, &1, blank))
    |> then(&Regex.replace(~r/^[ \t]*#[^\n]*$/m, &1, ""))
  end

  defp code_lines(source) do
    @doc_heredoc
    |> Regex.replace(source, fn doc -> String.replace(doc, ~r/[^\n]/, "") end)
    |> String.split("\n")
    |> Enum.with_index(1)
  end
end
