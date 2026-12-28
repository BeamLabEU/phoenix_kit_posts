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

  # The month name and the word order are core's catalogue entries, so the
  # assertions name what core returns for the locale rather than a literal:
  # a reworded abbreviation in a later core is not a posts failure.
  for locale <- ~w(en et ru) do
    test "a date in #{locale} is core's month name in core's word order" do
      Gettext.put_locale(PhoenixKitWeb.Gettext, unquote(locale))

      month = PhoenixKit.Utils.Date.short_month(1)

      expected =
        Gettext.gettext(PhoenixKitWeb.Gettext, "%{month} %{day}, %{year}",
          month: month,
          day: "05",
          year: 2026
        )

      result = Dates.short_date(~D[2026-01-05])

      assert result == expected
      assert result =~ month
      assert result =~ "05"
      assert result =~ "2026"
    end
  end

  test "English keeps the format the pages had" do
    Gettext.put_locale(PhoenixKitWeb.Gettext, "en")
    assert Dates.short_date(~D[2026-01-05]) == "Jan 05, 2026"
  end

  test "the month name follows the locale where core translates it" do
    Gettext.put_locale(PhoenixKitWeb.Gettext, "en")
    english = PhoenixKit.Utils.Date.short_month(8)

    Gettext.put_locale(PhoenixKitWeb.Gettext, "ru")
    russian = PhoenixKit.Utils.Date.short_month(8)

    # Only meaningful while core carries a Russian month name; when it does,
    # the page must show it and not the English one `Calendar.strftime/2` wrote.
    if russian != english do
      assert Dates.short_date(~D[2026-08-05]) =~ russian
      refute Dates.short_date(~D[2026-08-05]) =~ english
    end
  end

  test "nil is empty" do
    assert Dates.short_date(nil) == ""
    assert Dates.short_datetime(nil) == ""
  end
end
