defmodule PhoenixKitPosts.Web.Settings do
  @moduledoc """
  LiveView for posts module configuration and settings management.

  This module provides a comprehensive interface for managing all aspects
  of the PhoenixKit posts system, including:

  - **Content Limits**: Configure max media, title length, subtitle, content, tags
  - **Module Configuration**: Enable/disable module, set pagination, default status
  - **Feature Toggles**: Control likes, scheduling, groups, SEO

  Reposts, post approval and a mention limit are not offered: nothing in the
  module implements them, so a control for them would change nothing.

  ## Route

  This LiveView is mounted at `{prefix}/admin/settings/posts` and requires
  appropriate admin permissions.

  Note: `{prefix}` is your configured PhoenixKit URL prefix (default: `/phoenix_kit`).

  ## Features

  - Real-time settings updates with immediate effect
  - Input validation with user-friendly error messages
  - Preview of limits and examples
  - Organized by category for easy navigation

  ## Permissions

  Needs `posts.settings` (checked at mount and on every write event, besides
  the tab's own `permission:`). Saving writes only the `posts_*` keys this
  page shows; any other key in the submitted params is ignored.
  """

  use PhoenixKitWeb, :live_view
  # Rebind gettext macros to the posts module's own catalogs (priv/gettext).
  use Gettext, backend: PhoenixKitPosts.Gettext

  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes
  alias PhoenixKitPosts.Access
  alias PhoenixKitPosts.Post

  # The title and subtitle caps are their columns' widths — `Post.column_widths/0`,
  # the same map the migration chain builds its DDL from — never a second
  # hard-coded number: a column widened by a later chain version must widen
  # what this page accepts, advertises and resets to along with it.
  @title_column_width Post.column_widths().title
  @subtitle_column_width Post.column_widths().sub_title

  # The keys this page owns. "save" writes these and nothing else: the form
  # params are client-supplied, and writing every key in them let anyone on
  # this page set ANY site setting.
  @defaults %{
    # Content Limits
    "posts_max_media" => "10",
    "posts_max_title_length" => Integer.to_string(@title_column_width),
    "posts_max_subtitle_length" => Integer.to_string(@subtitle_column_width),
    "posts_max_content_length" => "50000",
    "posts_max_tags" => "20",
    # Module Configuration
    "posts_enabled" => "true",
    "posts_per_page" => "20",
    "posts_default_status" => "draft",
    # Feature Toggles
    "posts_likes_enabled" => "true",
    "posts_allow_scheduling" => "true",
    "posts_allow_groups" => "true",
    "posts_seo_auto_slug" => "true",
    "posts_show_view_count" => "true"
  }

  # The numeric keys with the range their inputs advertise. The posts list
  # and the editor read these as integers, so anything else is refused here
  # rather than stored: `type="number"` alone lets "1e2" through, and the
  # params are client-supplied anyway.
  @integer_ranges %{
    "posts_max_media" => 0..50,
    "posts_max_title_length" => 10..@title_column_width,
    "posts_max_subtitle_length" => 10..@subtitle_column_width,
    "posts_max_content_length" => 100..100_000,
    "posts_max_tags" => 0..100,
    "posts_per_page" => 5..100
  }

  def mount(_params, _session, socket) do
    if Access.can_change_settings?(socket.assigns[:phoenix_kit_current_scope]) do
      {:ok, assign_page(socket)}
    else
      {:ok, refuse(socket)}
    end
  end

  defp refuse(socket) do
    socket
    |> put_flash(:error, gettext("You don't have permission to change the Posts settings"))
    |> push_navigate(to: Routes.path("/admin"))
  end

  defp assign_page(socket) do
    socket
    # Trail: Admin Panel / Settings / Posts — the page lives in Settings.
    |> assign(:page_title, gettext("Posts"))
    |> assign(:page_section, gettext("Settings"))
    |> assign(:page_section_path, Routes.path("/admin/settings"))
    |> assign(:page_crumbs, [])
    |> assign(:page_subtitle, gettext("Configure posts module behavior, limits, and features"))
    |> assign(:project_title, Settings.get_project_title())
    |> assign(:saving, false)
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, load_settings(socket)}
  end

  def handle_event(event, params, socket) when event in ["save", "reset_defaults"] do
    if Access.can_change_settings?(socket.assigns[:phoenix_kit_current_scope]) do
      handle_settings_event(event, params, socket)
    else
      {:noreply,
       put_flash(
         socket,
         :error,
         gettext("You don't have permission to change the Posts settings")
       )}
    end
  end

  defp handle_settings_event("save", params, socket) do
    socket = assign(socket, :saving, true)

    settings =
      case Map.get(params, "settings") do
        # Only this page's keys, and only scalar values: a crafted list or
        # map would otherwise reach `to_string/1` and crash the event.
        %{} = submitted ->
          submitted
          |> Map.take(Map.keys(@defaults))
          |> Map.filter(fn {_key, value} ->
            is_binary(value) or is_number(value) or is_boolean(value)
          end)

        _ ->
          %{}
      end

    settings = Map.new(settings, fn {key, value} -> {key, to_string(value)} end)

    socket =
      case Enum.find(settings, fn {key, value} -> not valid_value?(key, value) end) do
        nil ->
          store_settings(socket, settings)

        # Nothing is written when one value is refused: half a form saved
        # under "not saved" would be the worse answer.
        {key, _value} ->
          range = Map.fetch!(@integer_ranges, key)

          put_flash(
            socket,
            :error,
            gettext("Settings not saved: %{setting} must be a whole number from %{min} to %{max}",
              setting: setting_label(key),
              min: range.first,
              max: range.last
            )
          )
      end

    {:noreply, assign(socket, :saving, false)}
  end

  defp handle_settings_event("reset_defaults", _params, socket) do
    Enum.each(@defaults, fn {key, value} ->
      Settings.update_setting(key, to_string(value))
    end)

    {:noreply,
     socket
     |> put_flash(:info, gettext("Settings reset to defaults"))
     |> load_settings()}
  end

  defp store_settings(socket, settings) do
    results = Enum.map(settings, fn {key, value} -> Settings.update_setting(key, value) end)

    if Enum.all?(results, &match?({:ok, _}, &1)) do
      socket
      |> put_flash(:info, gettext("Settings saved successfully"))
      |> load_settings()
    else
      put_flash(socket, :error, gettext("Failed to save some settings"))
    end
  end

  defp valid_value?(key, value) do
    case Map.fetch(@integer_ranges, key) do
      {:ok, range} ->
        case Integer.parse(value) do
          {int, ""} -> int in range
          _ -> false
        end

      :error ->
        true
    end
  end

  # The numeric settings as the form labels them.
  defp setting_label("posts_max_media"), do: gettext("Max Media Per Post")
  defp setting_label("posts_max_title_length"), do: gettext("Max Title Length")
  defp setting_label("posts_max_subtitle_length"), do: gettext("Max Subtitle Length")
  defp setting_label("posts_max_content_length"), do: gettext("Max Content Length")
  defp setting_label("posts_max_tags"), do: gettext("Max Tags")
  defp setting_label("posts_per_page"), do: gettext("Posts Per Page")

  # A title/subtitle limit stored above its column's width (the page once
  # allowed 500/1000) shows as the width, which is what the editor applies,
  # so saving the form unchanged is not refused.
  defp column_capped(key, width) do
    default = Integer.to_string(width)

    case Integer.parse(Settings.get_setting(key, default) || "") do
      {int, ""} -> int |> min(width) |> Integer.to_string()
      _ -> default
    end
  end

  defp load_settings(socket) do
    socket
    # The columns' widths, which the inputs advertise as their `max`
    |> assign(:title_column_width, @title_column_width)
    |> assign(:subtitle_column_width, @subtitle_column_width)
    # Content Limits
    |> assign(:posts_max_media, Settings.get_setting("posts_max_media", "10"))
    |> assign(
      :posts_max_title_length,
      column_capped("posts_max_title_length", @title_column_width)
    )
    |> assign(
      :posts_max_subtitle_length,
      column_capped("posts_max_subtitle_length", @subtitle_column_width)
    )
    |> assign(
      :posts_max_content_length,
      Settings.get_setting("posts_max_content_length", "50000")
    )
    |> assign(:posts_max_tags, Settings.get_setting("posts_max_tags", "20"))
    # Module Configuration
    |> assign(:posts_enabled, Settings.get_setting("posts_enabled", "true"))
    |> assign(:posts_per_page, Settings.get_setting("posts_per_page", "20"))
    |> assign(:posts_default_status, Settings.get_setting("posts_default_status", "draft"))
    # Feature Toggles
    |> assign(:posts_likes_enabled, Settings.get_setting("posts_likes_enabled", "true"))
    |> assign(
      :posts_allow_scheduling,
      Settings.get_setting("posts_allow_scheduling", "true")
    )
    |> assign(:posts_allow_groups, Settings.get_setting("posts_allow_groups", "true"))
    |> assign(:posts_seo_auto_slug, Settings.get_setting("posts_seo_auto_slug", "true"))
    |> assign(:posts_show_view_count, Settings.get_setting("posts_show_view_count", "true"))
  end

  @doc """
  Lightweight in-card section heading (icon + title + rule). Local copy of
  core's `Core.FormSection.section_header/1` under a distinct name, so this
  package renders identically without requiring a core release that exports
  it (and won't conflict with the core import once it does).
  """
  attr(:icon, :string, required: true)
  attr(:title, :string, required: true)
  attr(:class, :string, default: nil)

  def settings_section_header(assigns) do
    ~H"""
    <div class={["flex items-center gap-2 pt-4 first:pt-0", @class]}>
      <.icon name={@icon} class="w-4 h-4 text-primary/70" />
      <h3 class="text-sm font-semibold uppercase tracking-wide text-base-content/60">
        {@title}
      </h3>
      <div class="flex-1 border-t border-base-300 ml-2"></div>
    </div>
    """
  end
end
