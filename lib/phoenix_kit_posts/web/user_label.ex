defmodule PhoenixKitPosts.Web.UserLabel do
  @moduledoc """
  Whose post or group, as this viewer may see it: the email under
  `PhoenixKitPosts.Access.can_see_author_email?/2`, else the username. One
  rule for the posts list, the post page, the groups page and the editor's
  Groups card.
  """

  use Gettext, backend: PhoenixKitPosts.Gettext

  alias PhoenixKitPosts.Access

  @doc "The label for the owner of `record`, a post or a group with `:user` preloaded."
  def owner(scope, record) do
    cond do
      is_nil(record.user) -> gettext("Unknown")
      Access.can_see_author_email?(scope, record) -> record.user.email
      true -> Map.get(record.user, :username) || gettext("Another user")
    end
  end
end
