defmodule BstsSite.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  require Logger

  alias BstsSite.Demos.DefaultCache
  alias BstsSite.Demos.Hero
  alias BstsSite.Demos.Hindsight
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
      Task.start(fn ->
        # Warm-up is about a dozen fits. Run it below request priority so
        # pages served while it works stay responsive.
        Process.flag(:priority, :low)
        warmup()
      end)
    end
  end

  defp default_fits do
    [
      marketing_mcmc: &BstsSiteWeb.Demos.MarketingLive.default_fit/0,
      policy_mcmc: &BstsSiteWeb.Demos.PolicyLive.default_fit/0,
      demand_fit: &BstsSiteWeb.Demos.DemandLive.default_fit/0,
      counterfactual_fit: &BstsSiteWeb.Engine.CounterfactualLive.default_fit/0,
      gibbs_run: &BstsSiteWeb.Engine.GibbsLive.default_fit/0,
      calibration_sweep: &BstsSiteWeb.Trust.CalibrationLive.default_fit/0,
      diagnostics_result: &BstsSiteWeb.Trust.DiagnosticsLive.default_fit/0
    ]
  end

  defp warmup do
    DefaultCache.get(:hub, fn ->
      prepared = Hero.prepare()
      %{prepared: prepared, demo: Hero.default_run(prepared)}
    end)

    DefaultCache.get(:speed, fn -> Speed.prepare() end)

    # Discarded: the smoother chapter's first trajectory draw pays JIT
    # compilation of the random-number kernels.
    Hindsight.draw(Hindsight.prepare(), 0)

    # Discarded: the first race pays JIT compilation, which would otherwise
    # land in the first visitor's "measured live" bars.
    Speed.race()

    # The sampling pages open with their default result drawn. Each fit is
    # deterministic, so prime them here; a page visited before its turn falls
    # back to running the fit itself.
    Enum.each(default_fits(), fn {key, fit} ->
      # Always overwrite: a visitor who arrived mid-warmup may have stored a
      # result timed under contention and JIT compilation.
      {us, result} = :timer.tc(fn -> DefaultCache.warm_then_run(fit) end)
      DefaultCache.put(key, result)
      Logger.info("warmup #{key} ready in #{div(us, 1000)} ms")
    end)

    :ok
  rescue
    error ->
      Logger.warning("JIT warmup failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      :ok
  end
end
