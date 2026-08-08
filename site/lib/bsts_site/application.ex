defmodule BstsSite.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  require Logger

  alias BstsSite.Demos.DefaultCache
  alias BstsSite.Demos.Hero
  alias BstsSite.Demos.Speed

  @impl true
  def start(_type, _args) do
    children = [
      BstsSiteWeb.Telemetry,
      {DNSCluster, query: Application.get_env(:bsts_site, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: BstsSite.PubSub},
      BstsSite.Demos.Limiter,
      # Start to serve requests, typically the last entry
      BstsSiteWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: BstsSite.Supervisor]

    case Supervisor.start_link(children, opts) do
      {:ok, _pid} = ok ->
        maybe_warmup()
        ok

      other ->
        other
    end
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    BstsSiteWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  # First-visitor latency must not pay JIT compilation. When a defn compiler
  # is configured (BSTS_SITE_NX_BACKEND=exla), fire a non-blocking warmup
  # that both compiles the hot kernels and primes the DefaultCache so the
  # first real visitor to the hub/speed pages gets a cache hit.
  defp maybe_warmup do
    defn_opts = Application.get_env(:nx, :default_defn_options, [])

    if Keyword.get(defn_opts, :compiler) do
      Task.start(fn -> warmup() end)
    end
  end

  defp warmup do
    DefaultCache.get(:hub, fn ->
      prepared = Hero.prepare()
      %{prepared: prepared, demo: Hero.run(prepared, 12, 4)}
    end)

    DefaultCache.get(:speed, fn -> Speed.prepare() end)

    :ok
  rescue
    error ->
      Logger.warning("JIT warmup failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      :ok
  end
end
