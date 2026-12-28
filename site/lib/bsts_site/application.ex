defmodule BstsSite.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  require Logger

  alias BstsSite.Demos.DefaultCache
  alias BstsSite.Demos.Hero
  alias BstsSite.Demos.Hindsight
  alias BstsSite.Demos.Limiter
  alias BstsSite.Demos.Speed

  @warmup_slot_wait_ms 500
  @warmup_slot_attempts 240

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
      place_study: &BstsSiteWeb.Demos.PlaceStudyLive.default_fit/0,
      plan_check: &BstsSiteWeb.CheckLive.default_fit/0,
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
    # land in the first visitor's "measured live" bars. It samples, so it
    # takes a slot like the fits below.
    if with_slot(&Speed.race/0, @warmup_slot_attempts) == :busy do
      Logger.info("warmup race skipped: no sampling slot free")
    end

    # The sampling pages open with their default result drawn. Each fit is
    # deterministic, so prime them here; a page visited before its turn falls
    # back to running the fit itself.
    Enum.each(default_fits(), fn {key, fit} ->
      # Always overwrite: a visitor who arrived mid-warmup may have stored a
      # result timed under contention and JIT compilation.
      timed_fit = fn -> :timer.tc(fn -> DefaultCache.warm_then_run(fit) end) end

      case with_slot(timed_fit, @warmup_slot_attempts) do
        {:ok, {us, result}} ->
          DefaultCache.put(key, result)
          Logger.info("warmup #{key} ready in #{div(us, 1000)} ms")

        :busy ->
          Logger.info("warmup #{key} skipped: no sampling slot free")
      end
    end)

    :ok
  rescue
    error ->
      Logger.warning("JIT warmup failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      :ok
  end

  # Warm-up work takes a sampling slot like any visitor's fit, so warm-up plus
  # early visitors never exceed the Limiter's global cap. When every slot is
  # taken, wait for one instead of piling on.
  defp with_slot(_fun, 0), do: :busy

  defp with_slot(fun, attempts) do
    case Limiter.run(fun) do
      {:ok, result} ->
        {:ok, result}

      :busy ->
        Process.sleep(@warmup_slot_wait_ms)
        with_slot(fun, attempts - 1)
    end
  end
end
