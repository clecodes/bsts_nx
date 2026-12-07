defmodule BstsSiteWeb.StoryTest do
  use BstsSiteWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias BstsSiteWeb.Story

  describe "exec_badge/1" do
    test "claims live computation for an untagged (non-cached) execution map" do
      html =
        render_component(&Story.exec_badge/1,
          execution: %{method_used: :scalar_forecast_filter, elapsed_ms: 6}
        )

      assert html =~ "computed live on this server"
      refute html =~ "cached"
    end

    test "renders honest cached wording when execution is tagged cached: true" do
      html =
        render_component(&Story.exec_badge/1,
          execution: %{method_used: :scalar_forecast_filter, elapsed_ms: 6, cached: true}
        )

      assert html =~ "first computed live on this server"
      assert html =~ "cached"
    end
  end
end
