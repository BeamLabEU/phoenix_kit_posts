defmodule PhoenixKitPosts.GridTest do
  @moduledoc """
  `PhoenixKitPosts.Grid`: the `<Grid>` markup the editor writes for several
  pictures, and the HTML the post page draws from it (Publishing's markup,
  drawn with fixed classes because the sanitizer drops `style`).
  """

  use ExUnit.Case, async: true

  alias PhoenixKitPosts.Grid
  alias PhoenixKitPosts.Web.Details

  @a "01a2be12-477a-7de2-960d-0e73fec98768"
  @b "01A2BE12-4783-769B-AAD1-49BDC99F4C1F"

  describe "markup/1" do
    test "one <Image> per picture, as Publishing writes it; columns follow the count up to 4" do
      assert Grid.markup([%{file_uuid: @a, alt: "pic 1"}, %{file_uuid: @b, alt: "pic 2"}]) ==
               """
               <Grid columns="2" gap="1rem">
               <Image file_uuid="#{@a}" alt="pic 1"/>
               <Image file_uuid="#{String.downcase(@b)}" alt="pic 2"/>
               </Grid>\
               """

      seven = for _ <- 1..7, do: %{file_uuid: @a, alt: ""}
      assert Grid.markup(seven) =~ ~s(<Grid columns="4")
    end

    test "a # in a file name does not become a hashtag of the post" do
      assert PhoenixKitPosts.parse_hashtags(Grid.markup([%{file_uuid: @a, alt: "sale #summer"}])) ==
               []
    end

    test "alt text cannot break out of the attribute, and a bad id is left out" do
      markup = Grid.markup([%{file_uuid: @a, alt: ~s(a"b<x>\nc)}, %{file_uuid: "x\" y", alt: ""}])

      assert markup =~ ~s(<Image file_uuid="#{@a}" alt="abxc"/>)
      assert length(Regex.scan(~r/<Image /, markup)) == 1
    end
  end

  describe "the editor" do
    test "keeps the grid and its pictures whole" do
      assert Grid.preserve_tags() == ["Grid", "Image"]
    end

    test "draws a picture's thumbnail from its file id, and nothing for anything else" do
      assert Grid.media_url("Image", %{"file_uuid" => @b}) =~ String.downcase(@b)
      assert Grid.media_url("Image", %{"file_uuid" => "../etc"}) == nil
      assert Grid.media_url("Image", %{}) == nil
      assert Grid.media_url("Grid", %{"file_uuid" => @a}) == nil
    end
  end

  describe "a grid of <Image> tags on the post page" do
    test "draws each picture from its file id" do
      html =
        Details.__render_content__(Grid.markup([%{file_uuid: @a, alt: "A dog"}]) <> "\n", nil)

      assert html =~ ~r/<img src="[^"]*#{@a}[^"]*" alt="A dog"/
    end
  end

  describe "the post page" do
    test "draws a grid of the pictures with the chosen columns, gap, shape and fit" do
      html =
        Details.__render_content__(
          """
          Before.

          <Grid columns="4" columns_sm="1" gap="8px" ratio="1/1" fit="contain">
          ![A dog](https://example.com/a.jpg)
          ![B](/files/b.jpg)
          </Grid>

          After.
          """,
          nil
        )

      assert html =~ "<p>Before.</p>"
      assert html =~ "<p>After.</p>"
      refute html =~ "Grid"
      assert [grid] = Regex.run(~r/<div class="pk-post-grid[^"]*"/, html)
      assert grid =~ "grid-cols-1 sm:grid-cols-4 gap-2"
      assert html =~ ~s(src="https://example.com/a.jpg" alt="A dog")
      assert html =~ ~s(src="/files/b.jpg")
      assert html =~ "aspect-square h-auto object-contain"
    end

    test "defaults: three columns, two on a phone, the pictures' own shapes" do
      html = Details.__render_content__("<Grid>\n![a](https://e.com/a.jpg)\n</Grid>\n", nil)

      assert html =~ "grid-cols-2 sm:grid-cols-3 gap-4"
      refute html =~ "aspect-"
    end

    test "leaves out pictures that are not http(s) or a path, and a grid left empty" do
      html =
        Details.__render_content__(
          """
          <Grid>
          ![x](javascript:alert(1))
          ![y](//evil.example/y.jpg)
          ![ok](https://e.com/ok.jpg)
          </Grid>

          <Grid>
          ![x](data:image/png;base64,AAAA)
          </Grid>
          """,
          nil
        )

      assert length(Regex.scan(~r/<img /, html)) == 1
      assert html =~ "https://e.com/ok.jpg"
      assert length(Regex.scan(~r/pk-post-grid/, html)) == 1
    end

    test "a <Grid> inside a code block stays code" do
      html =
        Details.__render_content__(
          "```\n<Grid>\n![a](https://e.com/a.jpg)\n</Grid>\n```\n",
          nil
        )

      assert html =~ "&lt;Grid&gt;"
      refute html =~ "pk-post-grid"
    end

    test "a code block is found as Markdown finds it" do
      grid = "<Grid>\n![a](https://e.com/a.jpg)\n</Grid>\n"

      # Indented, and closed by a longer line: the first grid is code, the second drawn.
      for {open, close} <- [{"  ```", "  ```"}, {"```", "`````"}, {"~~~ x", "~~~~"}] do
        html = Details.__render_content__("#{open}\n#{grid}#{close}\n\n#{grid}", nil)
        assert html =~ "&lt;Grid&gt;"
        assert length(Regex.scan(~r/pk-post-grid/, html)) == 1, "with #{open} and #{close}"
      end

      # Three backticks around a word are inline code, not the start of a block.
      assert Details.__render_content__("```x``` is code\n\n#{grid}", nil) =~ "pk-post-grid"
    end

    test "a description over several lines does not break the grid" do
      html =
        Details.__render_content__(
          "<Grid>\n![one\n\n# two](https://e.com/a.jpg)\n![b](https://e.com/b.jpg)\n</Grid>\n",
          nil
        )

      assert html =~ ~s(alt="one # two")
      refute html =~ "<h1"
      assert length(Regex.scan(~r/<img /, html)) == 2
    end

    test "attribute values are escaped into the HTML" do
      html =
        Details.__render_content__(
          "<Grid>\n![a \"b\" <c>](https://e.com/a.jpg?x=1&y=2)\n</Grid>\n",
          nil
        )

      refute html =~ ~s(alt="a "b")
      assert html =~ "x=1&amp;y=2"
    end
  end
end
