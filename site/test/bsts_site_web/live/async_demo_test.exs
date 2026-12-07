defmodule BstsSiteWeb.AsyncDemoTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias BstsSiteWeb.AsyncDemo
  alias Phoenix.LiveView.Socket

  defp socket(assigns) do
    %Socket{assigns: Map.merge(%{__changed__: %{}}, assigns)}
  end

  describe "handle_result/3" do
    test "busy outcome sets busy: true, clears running, leaves error false" do
      socket = socket(%{running: true, busy: false, error: false})

      result =
        AsyncDemo.handle_result(socket, {:ok, :busy},
          page: __MODULE__,
          apply_result: fn socket, _result -> socket end
        )

      assert result.assigns.running == false
      assert result.assigns.busy == true
      assert result.assigns.error == false
    end

    test "exit outcome logs the crash and sets error: true, busy: false (not busy)" do
      socket = socket(%{running: true, busy: false, error: false})

      log =
        capture_log(fn ->
          result =
            AsyncDemo.handle_result(socket, {:exit, {%RuntimeError{message: "boom"}, []}},
              page: __MODULE__,
              apply_result: fn socket, _result -> socket end
            )

          assert result.assigns.running == false
          assert result.assigns.busy == false
          assert result.assigns.error == true
        end)

      assert log =~ "demo fit crashed"
    end

    test "a fresh success applies the result via apply_result and clears busy/running" do
      socket = socket(%{running: true, busy: true, error: false})

      result =
        AsyncDemo.handle_result(socket, {:ok, %{value: 42}},
          page: __MODULE__,
          apply_result: fn socket, result ->
            Phoenix.Component.assign(socket, applied: result.value)
          end
        )

      assert result.assigns.running == false
      assert result.assigns.busy == false
      assert result.assigns.applied == 42
    end

    test "a stale success is dropped: apply_result is not called and running clears" do
      socket = socket(%{running: true, busy: false, error: false})

      result =
        AsyncDemo.handle_result(socket, {:ok, %{answer: :b}},
          page: __MODULE__,
          stale?: fn _result, _socket -> true end,
          apply_result: fn _socket, _result ->
            flunk("apply_result should not be called for a stale result")
          end
        )

      assert result.assigns.running == false
      refute Map.has_key?(result.assigns, :answer)
    end

    test "a custom running_flag (e.g. :racing) is honored instead of :running" do
      socket = socket(%{racing: true, busy: false, error: false})

      result =
        AsyncDemo.handle_result(socket, {:ok, :busy},
          running_flag: :racing,
          page: __MODULE__,
          apply_result: fn socket, _result -> socket end
        )

      assert result.assigns.racing == false
      assert result.assigns.busy == true
    end
  end

  describe "run_guarded/4" do
    test "no-ops (returns the socket unchanged) when already running" do
      socket = socket(%{running: true, busy: false, error: false})

      result = AsyncDemo.run_guarded(socket, :fit, fn -> :unused end)

      assert result == socket
    end

    test "no-ops under a custom running_flag when that flag is already set" do
      socket = socket(%{racing: true, busy: false, error: false})

      result = AsyncDemo.run_guarded(socket, :race, :racing, fn -> :unused end)

      assert result == socket
    end
  end
end
