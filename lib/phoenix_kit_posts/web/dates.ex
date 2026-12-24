defmodule PhoenixKitPosts.Web.Dates do
  @moduledoc """
  Dates on the posts pages, in the page's language and the site time zone.

  `Calendar.strftime/2` names months in English whatever the locale, so the
  pages use core's `PhoenixKit.Utils.Date` instead: `short_month/1` (core's
  translated month abbreviations), `to_site_date/1` and
  `format_short_datetime/1`. The date-only pattern is core's own
  `"%{month} %{day}, %{year}"` entry (`et`: `"%{day}. %{month} %{year}"`), so
  its word order is translated where core's catalogue translates it. All of it
  is in the core release this module requires.
  """

  alias PhoenixKit.Utils.Date, as: UtilsDate

  @doc "\"Jan 05, 2026\" (`et`: \"05. Jaan 2026\"); `\"\"` for `nil`."
  @spec short_date(DateTime.t() | NaiveDateTime.t() | Date.t() | nil) :: String.t()
  def short_date(nil), do: ""

  def short_date(value) do
    date = UtilsDate.to_site_date(value)

    Gettext.gettext(PhoenixKitWeb.Gettext, "%{month} %{day}, %{year}",
      month: UtilsDate.short_month(date.month),
      day: date.day |> Integer.to_string() |> String.pad_leading(2, "0"),
      year: date.year
    )
  end

  @doc "\"Jan 05, 2026 at 14:30\" in the site time zone; `\"\"` for `nil`."
  @spec short_datetime(DateTime.t() | NaiveDateTime.t() | nil) :: String.t()
  def short_datetime(value), do: UtilsDate.format_short_datetime(value)
end
