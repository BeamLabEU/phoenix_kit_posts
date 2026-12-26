defmodule PhoenixKitPosts.Web.FormErrors do
  @moduledoc """
  Says why a save was refused.

  The post and group forms are rebuilt from the submitted params after a
  refused save, so no field carries its error; the flash is the only place
  the reason can go. `with_reason/2` appends the changeset's first error to
  the flash's message: "Failed to create post: Content can't be blank".
  """

  use Gettext, backend: PhoenixKitPosts.Gettext

  alias PhoenixKitWeb.Components.Core.Input

  @doc """
  `message` followed by the first error of `reason` when it is a changeset
  with one, else `message` alone.
  """
  @spec with_reason(String.t(), term()) :: String.t()
  def with_reason(message, %Ecto.Changeset{errors: [_ | _] = errors}) do
    # Errors are prepended as the changeset is built, so the last one in the
    # list is the first that was found.
    "#{message}: #{describe(List.last(errors))}"
  end

  def with_reason(message, _reason), do: message

  # The group's (user_uuid, slug) constraint reports on its first field; the
  # message is about the slug and reads as a sentence of its own.
  defp describe({:user_uuid, {"you already have" <> _, _}}) do
    gettext("you already have a group with this slug")
  end

  defp describe({field, error}), do: "#{field_label(field)} #{translate(error)}"

  # This module's own changeset messages, which core's "errors" catalogue
  # does not hold; anything else is Ecto's and goes to core.
  defp translate({"must be in the future", _}), do: gettext("must be in the future")

  defp translate({"must be set when status is scheduled", _}),
    do: gettext("must be set when status is scheduled")

  defp translate({"must be lowercase letters, numbers, and hyphens only", _}),
    do: gettext("must be lowercase letters, numbers, and hyphens only")

  defp translate(error), do: Input.translate_error(error)

  defp field_label(:title), do: gettext("Title")
  defp field_label(:sub_title), do: gettext("Subtitle")
  defp field_label(:content), do: gettext("Content")
  defp field_label(:slug), do: gettext("Slug")
  defp field_label(:scheduled_at), do: gettext("Scheduled Publish Time")
  defp field_label(:repost_url), do: gettext("Repost URL")
  defp field_label(:name), do: gettext("Name")
  defp field_label(:description), do: gettext("Description")
  defp field_label(field), do: field |> to_string() |> Phoenix.Naming.humanize()
end
