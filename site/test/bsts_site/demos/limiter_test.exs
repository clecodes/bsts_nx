defmodule BstsSite.Demos.LimiterTest do
  use ExUnit.Case, async: false

  alias BstsSite.Demos.Limiter

  # Each test gets its own single-slot Limiter instance so it cannot interfere
  # with the app-supervised singleton (or other tests).
  setup do
    name = :"limiter_test_#{System.unique_integer([:positive])}"
    start_supervised!({Limiter, name: name, max: 1})
    %{server: name}
  end

  defp used(server), do: :sys.get_state(server).used
  defp clients(server), do: :sys.get_state(server).clients

  defp eventually(fun, attempts \\ 100) do
    if fun.() do
      :ok
    else
      if attempts == 0, do: flunk("condition never became true")
      Process.sleep(10)
      eventually(fun, attempts - 1)
    end
  end

  # A separate, uniquely-named instance with a higher global max, for tests
  # that need more than one global slot to isolate per-client behavior. Each
  # test's `setup` block already starts one supervised Limiter child under
  # the default `Limiter` id, so this one needs an explicit distinct `:id`
  # to avoid an {:already_started, _} clash.
  defp start_limiter(opts) do
    name = :"limiter_test_#{System.unique_integer([:positive])}"
    spec = Supervisor.child_spec({Limiter, Keyword.put(opts, :name, name)}, id: name)
    start_supervised!(spec)
    name
  end

  test "slot is released on normal completion", %{server: server} do
    assert {:ok, 42} = Limiter.run(fn -> 42 end, server)
    eventually(fn -> used(server) == 0 end)

    # The freed slot is immediately usable again.
    assert {:ok, :again} = Limiter.run(fn -> :again end, server)
    eventually(fn -> used(server) == 0 end)
  end

  test "slot is reclaimed when the calling process is killed mid-run", %{server: server} do
    parent = self()

    pid =
      spawn(fn ->
        Limiter.run(
          fn ->
            send(parent, :acquired)
            Process.sleep(:infinity)
          end,
          server
        )
      end)

    assert_receive :acquired, 1_000
    assert used(server) == 1
    assert Limiter.run(fn -> :nope end, server) == :busy

    Process.exit(pid, :kill)
    eventually(fn -> used(server) == 0 end)

    assert {:ok, :works} = Limiter.run(fn -> :works end, server)
  end

  test "explicit release then holder death does not double-release", %{server: server} do
    parent = self()

    pid =
      spawn(fn ->
        assert {:ok, :done} = Limiter.run(fn -> :done end, server)
        send(parent, :released)
        Process.sleep(:infinity)
      end)

    assert_receive :released, 1_000
    eventually(fn -> used(server) == 0 end)

    # The holder dies AFTER its slot was explicitly released. Demonitor with
    # :flush means no stray :DOWN may decrement the counter a second time.
    Process.exit(pid, :kill)
    Process.sleep(50)
    assert used(server) == 0

    # Occupy the single slot; if the kill had double-released, a second run
    # would sneak in here instead of getting :busy.
    holder =
      spawn(fn ->
        Limiter.run(
          fn ->
            send(parent, :held)
            Process.sleep(:infinity)
          end,
          server
        )
      end)

    assert_receive :held, 1_000
    assert used(server) == 1
    assert Limiter.run(fn -> :nope end, server) == :busy

    Process.exit(holder, :kill)
    eventually(fn -> used(server) == 0 end)
  end

  test "same client is busy on a second concurrent acquire even with global slots free" do
    server = start_limiter(max: 2)
    parent = self()

    pid =
      spawn(fn ->
        Limiter.run(
          fn ->
            send(parent, :acquired)
            Process.sleep(:infinity)
          end,
          client: "1.2.3.4",
          server: server
        )
      end)

    assert_receive :acquired, 1_000
    assert used(server) == 1

    # Global cap (2) has a free slot, but this client already holds its one.
    assert Limiter.run(fn -> :nope end, client: "1.2.3.4", server: server) == :busy

    Process.exit(pid, :kill)
    eventually(fn -> used(server) == 0 end)
  end

  test "two different clients each get a slot, up to the global max" do
    server = start_limiter(max: 2)
    parent = self()

    pid_a =
      spawn(fn ->
        Limiter.run(
          fn ->
            send(parent, {:acquired, :a})
            Process.sleep(:infinity)
          end,
          client: "1.1.1.1",
          server: server
        )
      end)

    assert_receive {:acquired, :a}, 1_000

    pid_b =
      spawn(fn ->
        Limiter.run(
          fn ->
            send(parent, {:acquired, :b})
            Process.sleep(:infinity)
          end,
          client: "2.2.2.2",
          server: server
        )
      end)

    assert_receive {:acquired, :b}, 1_000
    assert used(server) == 2

    # Global max reached; a third distinct client is turned away too.
    assert Limiter.run(fn -> :nope end, client: "3.3.3.3", server: server) == :busy

    Process.exit(pid_a, :kill)
    Process.exit(pid_b, :kill)
    eventually(fn -> used(server) == 0 end)
  end

  test "per-client count is released on normal completion, freeing the client to run again" do
    server = start_limiter(max: 2)

    assert {:ok, :done} = Limiter.run(fn -> :done end, client: "5.5.5.5", server: server)
    eventually(fn -> used(server) == 0 end)

    assert {:ok, :done_again} =
             Limiter.run(fn -> :done_again end, client: "5.5.5.5", server: server)

    eventually(fn -> used(server) == 0 end)
  end

  test "per-client count is released on kill-mid-run, freeing the client to run again" do
    server = start_limiter(max: 2)
    parent = self()

    pid =
      spawn(fn ->
        Limiter.run(
          fn ->
            send(parent, :acquired)
            Process.sleep(:infinity)
          end,
          client: "6.6.6.6",
          server: server
        )
      end)

    assert_receive :acquired, 1_000
    assert Limiter.run(fn -> :nope end, client: "6.6.6.6", server: server) == :busy

    Process.exit(pid, :kill)
    eventually(fn -> used(server) == 0 end)

    # Same client can acquire again once its slot is reclaimed via monitor.
    assert {:ok, :works} = Limiter.run(fn -> :works end, client: "6.6.6.6", server: server)
  end

  test "the clients map drops zero-count entries instead of growing unbounded" do
    server = start_limiter(max: 2)

    assert {:ok, :done} = Limiter.run(fn -> :done end, client: "7.7.7.7", server: server)
    eventually(fn -> used(server) == 0 end)
    assert clients(server) == %{}

    # Kill-mid-run path must clean up the same way.
    parent = self()

    pid =
      spawn(fn ->
        Limiter.run(
          fn ->
            send(parent, :acquired)
            Process.sleep(:infinity)
          end,
          client: "8.8.8.8",
          server: server
        )
      end)

    assert_receive :acquired, 1_000
    assert clients(server) == %{"8.8.8.8" => 1}

    Process.exit(pid, :kill)
    eventually(fn -> used(server) == 0 end)
    assert clients(server) == %{}
  end
end
