Code.require_file("../placebo_audit/placebo_audit.ex", __DIR__)

defmodule VerdictStudy do
  @moduledoc """
  Windows, measurement and scoring for the validation of `BstsNx.EffectVerdict`.

  DESIGN.md in this directory fixes the arms, measures and pass rules.

  A window is measured once (`measure/4`) and then judged under any lift,
  smallest effect and gate setting without another fit: a planted lift only
  shifts the estimate.
  """

  alias BstsNx.EffectVerdict
  alias BstsNx.EffectVerdict.Plan

  @horizon 28
  @history 454
  @arms [0.0, 0.5, -0.5, 0.8, -0.8, 1.0, -1.0, 2.0, -2.0]
  # The arms on which a wrong answer is a real risk.
  @hard [0.0, 0.5, -0.5, 0.8, -0.8, 1.0, -1.0]
  @draws 4000

  def arms, do: @arms

  # ---------------------------------------------------------------------------
  # Windows
  # ---------------------------------------------------------------------------

  def change_dates(name, values) do
    {first, last} = values |> Map.keys() |> Enum.min_max_by(& &1, Date)
    start = Date.add(first, @history + :erlang.phash2(name, @horizon))

    start
    |> Stream.iterate(&Date.add(&1, @horizon))
    |> Enum.take_while(&(Date.compare(Date.add(&1, @horizon - 1), last) != :gt))
  end

  @doc "Fits one window and keeps what judging it needs."
  def measure(name, values, change_date, settings) do
    plan =
      EffectVerdict.check_with(
        values,
        [change_date: change_date, smallest_effect: 0.10],
        settings
      )

    row = %{
      "series" => name,
      "change_date" => Date.to_iso8601(change_date),
      "history_reason" => nil,
      "outcome_reason" => nil,
      "naive" => naive(values, change_date)
    }

    case plan.stats do
      # Declined before any fit.
      nil ->
        Map.put(row, "history_reason", to_string(plan.reason))

      stats ->
        row =
          Map.merge(row, %{
            "scores" => stats.scores,
            "errors" => stats.errors,
            "year_score" => stats.year_score,
            "sd" => stats.sd
          })

        # Measured whatever the gate said, so that other settings can be tried.
        # With no inflation the half width scales by any inflation later.
        case EffectVerdict.measure(%{plan | reason: nil, inflation: 1.0}, values) do
          {:ok, estimate, half} -> Map.merge(row, %{"estimate" => estimate, "half" => half})
          {:error, reason, _} -> Map.put(row, "outcome_reason", to_string(reason))
        end
    end
  end

  # The mean of the 28 days after against the mean of the 28 days before, in logs.
  defp naive(values, change_date) do
    mean = fn range ->
      logs =
        for i <- range, value = values[Date.add(change_date, i)], value > 0, do: :math.log(value)

      if logs != [], do: Enum.sum(logs) / length(logs)
    end

    with before when is_number(before) <- mean.(-@horizon..-1),
         after_ when is_number(after_) <- mean.(0..(@horizon - 1)) do
      after_ - before
    else
      _ -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Judging
  # ---------------------------------------------------------------------------

  @doc """
  The verdict on a measured window with the lift `arm * m` planted.

  `settings` are gate settings of the library. `method: :naive` replaces the
  interval by thresholds on the pre/post difference, behind the same gate.
  """
  def judge(row, arm, m, settings) do
    case gate(row, m, settings) do
      {nil, inflation} -> answer(row, arm, m, inflation, settings)
      {reason, _} -> %{verdict: :cant_tell, reason: reason, eligible: false, covers: nil}
    end
  end

  defp gate(%{"history_reason" => reason}, _m, _settings) when is_binary(reason),
    do: {reason, nil}

  defp gate(row, m, settings) do
    plan = %Plan{
      change_date: nil,
      smallest_effect: m,
      good: :up,
      ignore: MapSet.new(),
      stats: %{
        scores: row["scores"],
        errors: row["errors"],
        year_score: row["year_score"],
        sd: row["sd"]
      }
    }

    judged = EffectVerdict.judge(plan, Map.delete(settings, :method))
    {judged.reason && to_string(judged.reason), judged.inflation}
  end

  defp answer(%{"outcome_reason" => reason}, _arm, _m, _inflation, _settings)
       when is_binary(reason),
       do: %{verdict: :cant_tell, reason: reason, eligible: true, covers: nil}

  defp answer(row, arm, m, inflation, settings) do
    shift = :math.log(1.0 + arm * m)

    case settings do
      %{method: :naive} ->
        %{
          verdict: naive_verdict(row["naive"], shift, m),
          reason: nil,
          eligible: true,
          covers: nil
        }

      _ ->
        estimate = row["estimate"] + shift
        half = inflation * row["half"]
        {verdict, reason, _} = EffectVerdict.decide(estimate, half, m, :up)

        %{
          verdict: verdict,
          reason: reason && to_string(reason),
          eligible: true,
          covers: abs(estimate - shift) <= half
        }
    end
  end

  defp naive_verdict(nil, _shift, _m), do: :cant_tell

  defp naive_verdict(difference, shift, m) do
    cond do
      difference + shift >= :math.log(1.0 + m) -> :worked
      difference + shift <= :math.log(1.0 - m) -> :harmed
      true -> :no_material_effect
    end
  end

  def score(_arm, :cant_tell), do: :declined

  def score(arm, verdict) do
    cond do
      arm >= 1.0 and verdict == :worked -> :correct
      arm <= -1.0 and verdict == :harmed -> :correct
      abs(arm) < 1.0 and verdict == :no_material_effect -> :correct
      true -> :wrong
    end
  end

  # ---------------------------------------------------------------------------
  # Summaries
  # ---------------------------------------------------------------------------

  @doc "Series that are not independent evidence share a cluster."
  def cluster("npm_" <> _), do: "npm"
  def cluster(series), do: series

  def family("npm_" <> _), do: "npm"
  def family("wiki" <> _), do: "wikimedia"
  def family("en.wik" <> _), do: "wikimedia"
  def family("commons" <> _), do: "wikimedia"
  def family(_), do: "city and transit"

  @doc "Every rate at smallest effect `m`, with intervals from resampling clusters."
  def summary(rows, m, settings, draws \\ @draws) do
    judged = judged(rows, m, settings)
    naive = judged(rows, m, Map.put(settings, :method, :naive))
    by_arm = Enum.group_by(judged, & &1.arm)

    arms =
      Map.new(@arms, fn arm ->
        results = by_arm[arm]
        eligible = Enum.filter(results, & &1.eligible)
        answered = Enum.reject(eligible, &(&1.score == :declined))

        {arm,
         %{
           wrong_rate: rate(answered, &(&1.score == :wrong), draws),
           wrong_share: rate(eligible, &(&1.score == :wrong), draws),
           answered: rate(eligible, &(&1.score != :declined), draws),
           decline_rate: rate(results, &(&1.score == :declined), draws),
           declines: results |> Enum.filter(&(&1.score == :declined)) |> count_by(& &1.reason),
           verdicts: count_by(results, & &1.verdict)
         }}
      end)

    zero = by_arm[0.0]
    eligible = Enum.filter(zero, & &1.eligible)

    %{
      windows: length(zero),
      series: zero |> Enum.map(& &1.series) |> Enum.uniq() |> length(),
      eligible: length(eligible),
      eligible_series: eligible |> Enum.map(& &1.series) |> Enum.uniq() |> length(),
      gate_passes: rate(zero, & &1.eligible, draws),
      coverage: eligible |> Enum.filter(&is_boolean(&1.covers)) |> rate(& &1.covers, draws),
      arms: arms,
      hard_wrong_share:
        rate(
          Enum.filter(judged, &(&1.eligible and &1.arm in @hard)),
          &(&1.score == :wrong),
          draws
        ),
      against_naive: difference(judged, naive, draws)
    }
  end

  @doc "The pass rules of DESIGN.md."
  def rules(summary) do
    arms = summary.arms
    hard = Enum.map(@hard, &arms[&1].wrong_share)
    easy = Enum.map([2.0, -2.0], &arms[&1].wrong_share)

    [
      rule(:coverage, at_least(summary.coverage, 0.93) and lower(summary.coverage) >= 0.90),
      rule(:hard_arms, Enum.all?(hard, &(at_most(&1, 0.05) and upper(&1) <= 0.08))),
      rule(:easy_arms, Enum.all?(easy, &at_most(&1, 0.03))),
      rule(:beats_naive, upper(summary.against_naive) < 0.0),
      rule(
        :gate_passes,
        at_least(summary.gate_passes, 0.20) and summary.eligible_series >= 15
      ),
      rule(:answers_at_zero, at_least(arms[0.0].answered, 0.40)),
      rule(
        :finds_large_effects,
        at_least(correct_share(arms[2.0], :worked), 0.70) and
          at_least(correct_share(arms[-2.0], :harmed), 0.70)
      )
    ]
  end

  def verdict(rows, settings, draws \\ @draws, m \\ 0.10) do
    summary = summary(rows, m, settings, draws)
    rules = rules(summary)

    cond do
      summary.eligible < 150 -> {:inconclusive, rules}
      Enum.all?(rules, & &1.holds) -> {:pass, rules}
      true -> {:fail, rules}
    end
  end

  defp correct_share(arm, verdict) do
    total = arm.answered.total
    if total > 0, do: %{rate: Map.get(arm.verdicts, verdict, 0) / total}, else: %{rate: nil}
  end

  defp rule(name, holds), do: %{rule: name, holds: holds}

  # An empty rate satisfies no rule.
  defp at_least(%{rate: nil}, _), do: false
  defp at_least(%{rate: rate}, limit), do: rate >= limit
  defp at_most(%{rate: nil}, _), do: false
  defp at_most(%{rate: rate}, limit), do: rate <= limit
  defp lower(%{interval: [lower, _]}), do: lower
  defp upper(%{interval: [_, upper]}), do: upper
  # Larger than any limit.
  defp upper(_), do: 2.0

  defp judged(rows, m, settings) do
    for row <- rows, arm <- @arms do
      result = judge(row, arm, m, settings)

      Map.merge(result, %{
        series: row["series"],
        arm: arm,
        score: score(arm, result.verdict)
      })
    end
  end

  defp count_by(items, fun),
    do: items |> Enum.group_by(fun) |> Map.new(fn {k, v} -> {k, length(v)} end)

  defp rate([], _fun, _draws), do: %{rate: nil, hits: 0, total: 0, series: 0}

  defp rate(items, fun, draws) do
    counts =
      items
      |> Enum.group_by(&cluster(&1.series))
      |> Enum.sort()
      |> Enum.map(fn {_, group} -> {Enum.count(group, fun), length(group)} end)

    hits = counts |> Enum.map(&elem(&1, 0)) |> Enum.sum()

    %{
      rate: hits / length(items),
      hits: hits,
      total: length(items),
      series: items |> Enum.map(& &1.series) |> Enum.uniq() |> length(),
      interval: resample(counts, fn [{h, t}] -> h / t end, draws)
    }
  end

  # Wrong share on the hard arms, method minus naive, on the same windows.
  defp difference(judged, naive, draws) do
    counts =
      Enum.zip(judged, naive)
      |> Enum.filter(fn {a, _} -> a.eligible and a.arm in @hard end)
      |> Enum.group_by(fn {a, _} -> cluster(a.series) end)
      |> Enum.sort()
      |> Enum.map(fn {_, pairs} ->
        {Enum.count(pairs, fn {a, _} -> a.score == :wrong end),
         Enum.count(pairs, fn {_, b} -> b.score == :wrong end), length(pairs)}
      end)

    if counts == [] do
      %{rate: nil}
    else
      statistic = fn [{a, b, t}] -> (a - b) / t end
      total = Enum.reduce(counts, fn {a, b, t}, {x, y, z} -> {x + a, y + b, z + t} end)
      %{rate: statistic.([total]), interval: resample(counts, statistic, draws)}
    end
  end

  # 95% interval of `statistic` of the summed counts, resampling whole clusters.
  defp resample(counts, statistic, draws) do
    counts = List.to_tuple(counts)
    size = tuple_size(counts)

    {values, _} =
      Enum.map_reduce(1..draws, :rand.seed_s(:exsss, 1), fn _, rand ->
        {sum, rand} =
          Enum.reduce(1..size, {nil, rand}, fn _, {sum, rand} ->
            {pick, rand} = :rand.uniform_s(size, rand)
            {add(sum, elem(counts, pick - 1)), rand}
          end)

        {statistic.([sum]), rand}
      end)

    sorted = Enum.sort(values)
    [Enum.at(sorted, round(0.025 * (draws - 1))), Enum.at(sorted, round(0.975 * (draws - 1)))]
  end

  defp add(nil, counts), do: counts
  defp add({a, b}, {c, d}), do: {a + c, b + d}
  defp add({a, b, c}, {d, e, f}), do: {a + d, b + e, c + f}
end
