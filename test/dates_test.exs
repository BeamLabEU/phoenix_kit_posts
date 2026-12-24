defmodule PhoenixKitPosts.Web.DatesTest do
  @moduledoc """
  The posts pages' dates follow the page's language: `Calendar.strftime/2`
  wrote "Jan 05, 2026" on an Estonian page.
  """
  use ExUnit.Case, async: false

  alias PhoenixKitPosts.Web.Dates

  setup do
    previous = Gettext.get_locale(PhoenixKitWeb.Gettext)
    on_exit(fn -> Gettext.put_locale(PhoenixKitWeb.Gettext, previous) end)
  end

  test "a date in English" do
    Gettext.put_locale(PhoenixKitWeb.Gettext, "en")
    assert Dates.short_date(~D[2026-01-05]) == "Jan 05, 2026"
  end

  test "a date in Estonian uses core's month name and word order" do
    Gettext.put_locale(PhoenixKitWeb.Gettext, "et")
    assert Dates.short_date(~D[2026-01-05]) == "05. Jaan 2026"
  end

  test "a date in Russian" do
    Gettext.put_locale(PhoenixKitWeb.Gettext, "ru")
    assert Dates.short_date(~D[2026-01-05]) =~ "Янв"
  end

  test "nil is empty" do
    assert Dates.short_date(nil) == ""
    assert Dates.short_datetime(nil) == ""
  end
end
