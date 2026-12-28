defmodule PhoenixKitPosts.FileReferences do
  @moduledoc """
  The places in this module's tables that point at a stored file, for the
  orphan-file check of core's storage (`c:PhoenixKit.Module.file_references/0`).

  A file one of these rows names is in use and must never be read as an orphan:
  core would queue it for `DeleteOrphanedFileJob`. Each pair is a table and the
  condition "this table does not reference the file"; core leaves the pair out
  when the table does not exist.

  Moved here verbatim from core's `PhoenixKit.Modules.Storage`, which keeps its
  own copy for module versions that predate the callback. A table of this
  module that holds a file reference belongs in this list: while this module
  supplies one, core's copy of its tables steps aside.
  """

  import Ecto.Query, only: [dynamic: 2]

  @spec pairs() :: [{String.t(), Ecto.Query.dynamic_expr()}]
  def pairs do
    [
      {"phoenix_kit_post_media",
       dynamic(
         [f],
         fragment(
           "NOT EXISTS (SELECT 1 FROM phoenix_kit_post_media pm WHERE pm.file_uuid = ?)",
           f.uuid
         )
       )},
      {"phoenix_kit_post_groups",
       dynamic(
         [f],
         fragment(
           "NOT EXISTS (SELECT 1 FROM phoenix_kit_post_groups pg WHERE pg.cover_image_uuid = ?)",
           f.uuid
         )
       )},
      {"phoenix_kit_posts",
       dynamic(
         [f],
         fragment(
           "NOT EXISTS (SELECT 1 FROM phoenix_kit_posts p WHERE p.metadata->>'featured_image_uuid' = ?::text)",
           f.uuid
         )
       )},
      # A file inserted into a post body is in the content only, as its signed
      # URL (`/file/<uuid>/<variant>/<token>`, behind any prefix or locale),
      # with no media row. A uuid holds no LIKE wildcard, so the pattern is
      # exact. One scan of the posts per candidate file: the orphan check is
      # an admin-started batch.
      {"phoenix_kit_posts",
       dynamic(
         [f],
         fragment(
           "NOT EXISTS (SELECT 1 FROM phoenix_kit_posts p WHERE p.content LIKE '%/file/' || ?::text || '/%')",
           f.uuid
         )
       )},
      # A picture in a grid is in the content as `<Image file_uuid="<uuid>"/>`
      # (`PhoenixKitPosts.Grid`), with no URL. Any case and spacing the grid
      # itself reads.
      {"phoenix_kit_posts",
       dynamic(
         [f],
         fragment(
           "NOT EXISTS (SELECT 1 FROM phoenix_kit_posts p WHERE p.content ~* ('file_uuid\\s*=\\s*\"' || ?::text || '\"'))",
           f.uuid
         )
       )}
    ]
  end
end
