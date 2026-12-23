defmodule BstsSiteWeb.StoryTest do
  use BstsSiteWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias BstsSiteWeb.Story

  defp badge_text(execution) do
    (&Story.exec_badge/1)
    |> render_component(execution: execution)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(".exec-badge")
    |> LazyHTML.text()
  end

  describe "exec_badge/1" do
    test "claims live computation for an untagged (non-cached) execution map" do
      badge =
        badge_text(%{method_used: :scalar_forecast_filter, elapsed_ms: 6})

      assert badge =~ "computed live on this server"
      refute badge =~ "cached"
    end

    test "renders honest cached wording when execution is tagged cached: true" do
      badge =
        badge_text(%{method_used: :scalar_forecast_filter, elapsed_ms: 6, cached: true})

      assert badge =~ "first computed live on this server"
      assert badge =~ "cached"
    end

    test "the cached marker is visible at phone width" do
      visible =
        (&Story.exec_badge/1)
        |> render_component(
          execution: %{method_used: :scalar_forecast_filter, elapsed_ms: 6, cached: true}
        )
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(".exec-badge > span:not(.hidden)")
        |> LazyHTML.text()

      assert visible =~ "cached"
    end
  end
end
