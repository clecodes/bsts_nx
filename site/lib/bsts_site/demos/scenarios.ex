defmodule BstsSite.Demos.Scenarios do
  @moduledoc """
  Seeded synthetic scenario builders.

  Every demo on the site runs on data generated here, with a fixed seed and a
  known planted truth. That is the point: the site never asks for trust — it
  plants an answer, hides it, and lets the model try to recover it.

  All generators are deterministic: the same parameters always produce the
  same series, so what a visitor sees is reproducible.
  """

  @doc """
  Deterministic Gaussian noise stream (Box-Muller over a seeded exsss state).
  Independent of the process dictionary, safe under concurrent LiveViews.
  """
  def noise(n, sd, seed) when is_integer(n) and n >= 0 do
    if n == 0 do
      []
    else
      noise_samples(n, sd, seed)
    end
  end

  defp noise_samples(n, sd, seed) do
    state = :rand.seed_s(:exsss, {seed, seed + 7919, seed + 104_729})

    # Box-Muller: generate pairs (cosine and sine components), then trim if n is odd
    pairs_needed = div(n + 1, 2)

    {values, _state} =
      Enum.flat_map_reduce(1..pairs_needed, state, fn _, st ->
        {u1, st} = :rand.uniform_s(st)
        {u2, st} = :rand.uniform_s(st)
        r = :math.sqrt(-2.0 * :math.log(max(u1, 1.0e-12)))
        theta = 2.0 * :math.pi() * u2
        z0 = r * :math.cos(theta) * sd
        z1 = r * :math.sin(theta) * sd
        {[z0, z1], st}
      end)

    Enum.take(values, n)
  end

  # Monday-first weekday offsets, in visits/day. They sum to zero, so the
  # weekly rhythm moves traffic between days without changing the weekly mean.
  @hero_weekly [28.0, 40.0, 36.0, 30.0, 12.0, -62.0, -84.0]

  @doc """
  The hub hero: 16 weeks of daily website traffic that grows slowly and
  breathes with the week (busy midweek, quiet weekends). A campaign goes live
  after 84 untreated days (1-based day 85, 0-based index 84) and its effect
  ramps in over the first days (like real carry-over effects do), peaking at
  `lift` visits/day. The noise seed is fixed, so moving the lift slider
  changes only the planted effect; the noise realization stays put.

  The baseline is deliberately within the model class the hero fits (a local
  linear trend plus a 7-day seasonal), so the recovery is honest: no hidden
  model mismatch flattering or damning the estimate. The engine chapters are
  where mismatch gets taught.

  Returns the observations plus the exact planted truth, including the
  noiseless trend and weekly components so the page can grade the model's
  decomposition as well as its effect estimate.
  """
  def hero(lift, noise_sd, opts \\ []) do
    seed = Keyword.get(opts, :seed, 42)
    total = 112
    pre_end = 84
    noise = noise(total, noise_sd, seed)

    rows =
      noise
      |> Enum.with_index()
      |> Enum.map(fn {noise_t, t} ->
        trend = 420.0 + 0.6 * t
        weekly = Enum.at(@hero_weekly, rem(t, 7))

        effect =
          if t >= pre_end do
            lift * (1.0 - :math.exp(-(t - pre_end + 1) / 4.0))
          else
            0.0
          end

        %{obs: trend + weekly + effect + noise_t, trend: trend, weekly: weekly, effect: effect}
      end)

    truth_effect = Enum.map(rows, & &1.effect)

    %{
      observations: Enum.map(rows, & &1.obs),
      pre_period: {1, pre_end},
      post_period: {pre_end + 1, total},
      pre_end: pre_end,
      truth: %{
        lift_per_day: lift * 1.0,
        cumulative_lift: Enum.sum(truth_effect),
        post_days: total - pre_end,
        trend: Enum.map(rows, & &1.trend),
        weekly: Enum.map(rows, & &1.weekly),
        effect: Enum.drop(truth_effect, pre_end)
      }
    }
  end
end
