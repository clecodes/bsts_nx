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
    test "says just now for an untagged (non-cached) execution map" do
      badge =
        badge_text(%{method_used: :scalar_forecast_filter, elapsed_ms: 6})

      assert badge =~ "calculated just now in 6 ms"
      refute badge =~ "earlier"
      refute badge =~ "saved"
    end

    test "says the result was saved when execution is tagged cached: true" do
      badge =
        badge_text(%{method_used: :scalar_forecast_filter, elapsed_ms: 6, cached: true})

      assert badge =~ "calculated earlier in 6 ms, saved"
      refute badge =~ "just now"
    end

    test "the saved marker is visible at phone width" do
      visible =
        (&Story.exec_badge/1)
        |> render_component(
          execution: %{method_used: :scalar_forecast_filter, elapsed_ms: 6, cached: true}
        )
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(".exec-badge > span:not(.hidden)")
        |> LazyHTML.text()

      assert visible =~ "saved"
    end
  end
end
