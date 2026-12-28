defmodule PhoenixKitPosts.Integration.DatesSiteZoneTest do
  @moduledoc """
  The posts pages show an instant on the site's calendar day and clock
  (Settings → `time_zone`), not on UTC's: a group created at 23:30 UTC on a
  site two hours ahead was made the next day.
  """

  use PhoenixKitPosts.DataCase, async: false

  alias PhoenixKit.Settings
  alias PhoenixKitPosts.Web.Dates

  setup do
    previous = Gettext.get_locale(PhoenixKitWeb.Gettext)
    Gettext.put_locale(PhoenixKitWeb.Gettext, "en")
    on_exit(fn -> Gettext.put_locale(PhoenixKitWeb.Gettext, previous) end)
  end

  # The zone is read through the settings cache, which outlives the sandbox
  # rollback, so the test puts UTC back itself.
  defp in_zone(zone, fun) do
    {:ok, _} = Settings.update_setting("time_zone", zone)

    try do
      fun.()
    after
      {:ok, _} = Settings.update_setting("time_zone", "0")
    end
  end

  test "a DateTime late in the UTC day lands on the site's next day" do
    in_zone("2", fn ->
      assert Dates.short_date(~U[2026-01-05 23:30:00Z]) =~ "06"
      refute Dates.short_date(~U[2026-01-05 23:30:00Z]) =~ "05"
      assert Dates.short_date(~N[2026-01-05 23:30:00]) =~ "06"
    end)
  end

  test "in UTC the same instant stays on its day" do
    in_zone("0", fn ->
      assert Dates.short_date(~U[2026-01-05 23:30:00Z]) =~ "05"
    end)
  end

  test "short_datetime shows the site's clock" do
    in_zone("2", fn ->
      result = Dates.short_datetime(~U[2026-01-05 23:30:00Z])

      assert result =~ "01:30"
      assert result =~ "06"
      assert result =~ "2026"
    end)
  end
end
