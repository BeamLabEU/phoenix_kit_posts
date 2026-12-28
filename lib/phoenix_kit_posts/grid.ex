defmodule PhoenixKitPosts.Grid do
  @moduledoc """
  Several pictures side by side in a post's body, written as Publishing's
  `<Grid>` component so the two modules read and write the same markup:

      <Grid columns="3" gap="1rem">
      <Image file_uuid="…" alt="A dog"/>
      <Image file_uuid="…" alt="Another"/>
      </Grid>

  The editor inserts one when several images are picked at once
  (`markup/1`); Leaf keeps it whole as a preserved tag (`preserve_tags/0`)
  and draws its pictures as thumbnails (`media_url/2`). The post page draws
  it with `expand/1` before the Markdown is rendered.

  Attributes, as in Publishing: `columns` 1–6 (3), `columns_sm` the columns
  under 640px (at most 2), `gap` a length (1rem), `ratio` `1/1`, `4/3`,
  `3/2`, `16/9`, `3/4` or `2/3` (the pictures' own shapes without one),
  `fit` `cover` or `contain`. A body picture is a Markdown image or
  Publishing's `<Image file_uuid="…"/>`.

  The page's sanitizer drops `style`, so where Publishing sets custom
  properties this maps each setting to a fixed Tailwind class. Every class
  is a literal below: the host's Tailwind finds them through `css_sources/0`.
  """

  alias PhoenixKit.Modules.Storage.URLSigner

  @tag "Grid"
  @max_columns 6
  @max_pictures 50

  @doc """
  The tags the editor keeps whole, for Leaf's `preserve_tags`: the grid and
  the pictures in it.
  """
  @spec preserve_tags() :: [String.t()]
  def preserve_tags, do: [@tag, "Image"]

  @doc """
  The thumbnail Leaf draws for a picture in a grid (its `media_url`).
  """
  @spec media_url(String.t(), map()) :: String.t() | nil
  def media_url("Image", %{"file_uuid" => uuid}) when is_binary(uuid) do
    if uuid?(uuid), do: URLSigner.signed_url(String.downcase(uuid), "medium")
  end

  def media_url(_tag, _attrs), do: nil

  @doc """
  The markup for pictures picked together, `[%{file_uuid: uuid, alt: alt}]`
  in order: one `<Image>` per picture, as Publishing writes it. Columns
  follow the count, up to 4, as in Publishing.
  """
  @spec markup([%{file_uuid: String.t(), alt: String.t()}]) :: String.t()
  def markup(pictures) when is_list(pictures) do
    columns = pictures |> length() |> min(4) |> max(1)

    body =
      pictures
      |> Enum.filter(&uuid?(&1.file_uuid))
      |> Enum.map_join("\n", fn %{file_uuid: uuid, alt: alt} ->
        ~s(<Image file_uuid="#{String.downcase(uuid)}" alt="#{clean_alt(alt)}"/>)
      end)

    ~s(<#{@tag} columns="#{columns}" gap="1rem">\n#{body}\n</#{@tag}>)
  end

  defp uuid?(value), do: Regex.match?(~r/\A[0-9a-fA-F-]{36}\z/, value)

  @doc """
  Markdown with each `<Grid>` block replaced by the HTML that draws it.
  Blocks inside a fenced code block are left as they are.
  """
  @spec expand(String.t()) :: String.t()
  def expand(markdown) when is_binary(markdown) do
    if String.contains?(markdown, "<" <> @tag) do
      markdown
      |> split_fences()
      |> Enum.map_join(fn
        {:code, text} -> text
        {:text, text} -> expand_text(text)
      end)
    else
      markdown
    end
  end

  # As Markdown reads one: up to three spaces before it, no backtick after the
  # opening backticks (that is inline code), and a closing line at least as long.
  @fence ~r/^ {0,3}(?:(?<b>`{3,})[^`\n]*\n.*?(?:^ {0,3}\k<b>`*[ \t]*$|\z)|(?<t>~{3,})[^\n]*\n.*?(?:^ {0,3}\k<t>~*[ \t]*$|\z))/ms

  defp split_fences(markdown) do
    @fence
    |> Regex.scan(markdown, return: :index)
    |> Enum.map(fn [{at, len} | _] -> {at, len} end)
    |> Enum.reduce({[], 0}, fn {at, len}, {acc, from} ->
      {[
         {:code, binary_part(markdown, at, len)},
         {:text, binary_part(markdown, from, at - from)} | acc
       ], at + len}
    end)
    |> then(fn {acc, from} ->
      Enum.reverse([{:text, binary_part(markdown, from, byte_size(markdown) - from)} | acc])
    end)
  end

  @block ~r/^[ \t]*<Grid(\s[^>]*)?>[ \t]*\n(.*?)^[ \t]*<\/Grid>[ \t]*$/ms

  defp expand_text(text) do
    Regex.replace(@block, text, fn _full, attrs, body ->
      case pictures(body) do
        [] -> ""
        pictures -> "\n" <> html(attributes(attrs), pictures) <> "\n"
      end
    end)
  end

  # ---- the pictures --------------------------------------------------------

  @markdown_image ~r/!\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)/
  @image_tag ~r/<Image\s([^>]*?)\/?>/

  defp pictures(body) do
    markdown =
      @markdown_image
      |> Regex.scan(body, return: :index)
      |> Enum.map(fn [{at, _}, alt, src] ->
        {at, %{src: slice(body, src), alt: slice(body, alt)}}
      end)

    tags =
      @image_tag
      |> Regex.scan(body, return: :index)
      |> Enum.flat_map(fn [{at, _}, attrs] ->
        case image_tag(attributes(slice(body, attrs))) do
          nil -> []
          picture -> [{at, picture}]
        end
      end)

    (markdown ++ tags)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
    |> Enum.filter(&safe_src?(&1.src))
    |> Enum.take(@max_pictures)
  end

  # http(s) or a path on this site; anything else (`javascript:`, `data:`,
  # `//host`) is left out rather than drawn as an empty cell.
  defp safe_src?("/" <> rest), do: not String.starts_with?(rest, "/")
  defp safe_src?(src), do: String.match?(src, ~r/\Ahttps?:\/\//i)

  defp slice(text, {at, len}), do: binary_part(text, at, len)

  defp image_tag(%{"file_uuid" => uuid} = attrs) do
    if uuid?(uuid) do
      %{src: URLSigner.signed_url(String.downcase(uuid), "large"), alt: Map.get(attrs, "alt", "")}
    end
  end

  defp image_tag(_attrs), do: nil

  defp attributes(nil), do: %{}

  defp attributes(text) do
    ~r/([a-zA-Z_][\w-]*)\s*=\s*"([^"]*)"/
    |> Regex.scan(text)
    |> Map.new(fn [_, name, value] -> {name, value} end)
  end

  # ---- the HTML ------------------------------------------------------------

  # Literal classes only: Tailwind reads them from this file.
  @columns %{
    1 => "sm:grid-cols-1",
    2 => "sm:grid-cols-2",
    3 => "sm:grid-cols-3",
    4 => "sm:grid-cols-4",
    5 => "sm:grid-cols-5",
    6 => "sm:grid-cols-6"
  }
  @columns_sm %{1 => "grid-cols-1", 2 => "grid-cols-2"}
  @ratios %{
    "1/1" => "aspect-square",
    "4/3" => "aspect-[4/3]",
    "3/2" => "aspect-[3/2]",
    "16/9" => "aspect-video",
    "3/4" => "aspect-[3/4]",
    "2/3" => "aspect-[2/3]"
  }

  defp html(attrs, pictures) do
    columns = int(attrs["columns"], 3, 1, @max_columns)
    columns_sm = int(attrs["columns_sm"], min(2, columns), 1, min(2, columns))
    ratio = Map.get(@ratios, String.replace(attrs["ratio"] || "", " ", ""))
    fit = if attrs["fit"] == "contain", do: "object-contain", else: "object-cover"

    grid =
      Enum.join(
        [
          "pk-post-grid not-prose grid my-6",
          @columns_sm[columns_sm],
          @columns[columns],
          gap(attrs["gap"])
        ],
        " "
      )

    image =
      Enum.join(
        ["block w-full m-0"] ++ if(ratio, do: [ratio, "h-auto", fit], else: ["h-auto"]),
        " "
      )

    cells =
      Enum.map_join(pictures, "", fn %{src: src, alt: alt} ->
        ~s(<div class="min-w-0"><img src="#{escape(src)}" alt="#{escape(one_line(alt))}" class="#{image}"></div>)
      end)

    # One line: a blank line inside would end Markdown's HTML block.
    ~s(<div class="#{grid}">#{cells}</div>)
  end

  defp one_line(text), do: String.replace(text, ~r/\s+/u, " ")

  defp int(value, default, low, high) do
    case Integer.parse(to_string(value || "")) do
      {n, ""} -> n |> max(low) |> min(high)
      _ -> default
    end
  end

  # Publishing's gap is any length up to 4rem; here, the nearest step.
  defp gap(value) do
    rem =
      case Regex.run(~r/\A\s*(\d+(?:\.\d+)?)(rem|em|px)\s*\z/, to_string(value || "")) do
        [_, n, "px"] -> parse_float(n) / 16
        [_, n, _] -> parse_float(n)
        _ -> 1.0
      end

    cond do
      rem <= 0 -> "gap-0"
      rem <= 0.25 -> "gap-1"
      rem <= 0.5 -> "gap-2"
      rem <= 0.75 -> "gap-3"
      rem <= 1.0 -> "gap-4"
      rem <= 1.5 -> "gap-6"
      true -> "gap-8"
    end
  end

  defp parse_float(text) do
    {n, _} = Float.parse(text)
    n
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  # `#` goes too: the text is part of the post's content, where a word after it
  # would be read as a hashtag.
  defp clean_alt(alt) do
    alt
    |> to_string()
    |> String.replace(~r/["\[\]\r\n<>#]/u, "")
    |> String.trim()
    |> String.slice(0, 100)
  end
end
