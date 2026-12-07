defmodule Examples.AudienceWorkflow do
  @moduledoc false

  alias BstsNx.{Components, Forecast, Forecaster}
  alias BstsNx.Applications.{AudienceForecast, MakegoodRisk}

  @data_path Path.expand("../data/audience_daily.csv", __DIR__)
  @training_days 56
  @alpha 0.10
  @reference_n 1000.0

  # This intentionally small reader handles the checked-in numeric fixture,
  # whose fields never contain quoted commas. Use a CSV library for other data.
  def load_data do
    [_header | lines] = @data_path |> File.read!() |> String.split(~r/\r?\n/, trim: true)

    Enum.map(lines, fn line ->
      [date, put, share, put_n, share_n, event, universe, spots] = String.split(line, ",")

      %{
        date: Date.from_iso8601!(date),
        put: proportion(put),
        share: proportion(share),
        put_effective_n: String.to_integer(put_n),
        share_effective_n: String.to_integer(share_n),
        scheduled_event: String.to_integer(event),
        universe: String.to_integer(universe),
        spots: String.to_integer(spots)
      }
    end)
  end

  def prepare(rows) do
    unless length(rows) == 70 do
      raise ArgumentError, "this example expects 56 training days and 14 holdout days"
    end

    unless Enum.all?(Enum.chunk_every(rows, 2, 1, :discard), fn [a, b] ->
             Date.diff(b.date, a.date) == 1
           end) do
      raise ArgumentError, "rows must be consecutive dates in ascending order"
    end

    {training, holdout} = Enum.split(rows, @training_days)

    %{
      training: training,
      holdout: holdout,
      training_x: regressors(training),
      future_x: regressors(holdout)
    }
  end

  def run(opts \\ []) do
    prepared = prepare(Keyword.get_lazy(opts, :rows, &load_data/0))
    num_samples = Keyword.get(opts, :num_samples, 120)
    burn_in = Keyword.get(opts, :burn_in, 120)

    # Distinct fit and predict seeds for separately modeled series. Combining
    # these rows assumes conditional independence between PUT and share.
    put = forecast_rate(prepared, :put, :put_effective_n, num_samples, burn_in, 4201, 4202)
    share = forecast_rate(prepared, :share, :share_effective_n, num_samples, burn_in, 4301, 4302)

    audience =
      AudienceForecast.combine(put, share, Enum.map(prepared.holdout, & &1.universe),
        metadata: %{units: :persons_per_spot, source: :synthetic_measured_audience}
      )

    risk =
      MakegoodRisk.evaluate(audience, Enum.map(prepared.holdout, & &1.spots), 2_500_000,
        reserve_quantile: 0.10
      )

    %{
      training: prepared.training,
      holdout: prepared.holdout,
      put_forecast: put,
      share_forecast: share,
      audience: audience,
      risk: risk,
      makegood_units: MakegoodRisk.expected_makegood_units(risk, 100_000),
      holdout_metrics: %{
        put: score(put, Enum.map(prepared.holdout, & &1.put)),
        share: score(share, Enum.map(prepared.holdout, & &1.share)),
        measured_audience: score(audience, Enum.map(prepared.holdout, &measured_audience/1))
      }
    }
  end

  defp forecast_rate(prepared, field, n_field, num_samples, burn_in, fit_seed, predict_seed) do
    observations = Enum.map(prepared.training, &logit(Map.fetch!(&1, field)))

    # Priors describe logit-scale changes. These are teaching choices, not
    # hyperparameters selected by inspecting the held-out observations.
    level =
      Components.local_level_spec(
        initial_state: Enum.find(observations, &is_number/1),
        initial_cov: 0.25,
        process_var: 0.0002,
        obs_var: 0.015,
        prior_shape: 3.0,
        prior_scale: 0.0004
      )

    regression =
      Components.regression_spec(prepared.training_x,
        var_beta: 0.0002,
        initial_cov_beta: 0.1,
        obs_var: 0.015,
        prior_shape: 3.0,
        prior_scale: 0.0004
      )

    composed = Components.compose_specs(level, regression)
    spec = %{composed | obs_prior_shape: 3.0, obs_prior_scale: 0.03}

    fit =
      Forecaster.fit(observations,
        model_spec: spec,
        observation_variance_weights: variance_weights(prepared.training, n_field),
        num_samples: num_samples,
        burn_in: burn_in,
        seed: fit_seed
      )

    result =
      Forecaster.predict(fit,
        horizon: length(prepared.holdout),
        future_regressors: prepared.future_x,
        future_observation_variance_weights: variance_weights(prepared.holdout, n_field),
        return: :draws,
        format: :tensors,
        seed: predict_seed
      )

    # Transform every simulated observation before summarizing or composing.
    # Draw-only results carry no alpha; specify the interval level explicitly.
    result.draws
    |> Forecast.new(alpha: @alpha)
    |> Forecast.map(&sigmoid/1, metadata: %{series: field, scale: :proportion})
  end

  defp regressors(rows) do
    rows
    |> Enum.map(fn row ->
      phase = 2.0 * :math.pi() * (Date.day_of_week(row.date) - 1) / 7.0
      [:math.sin(phase), :math.cos(phase), row.scheduled_event * 1.0]
    end)
    |> Nx.tensor(type: {:f, 64})
  end

  # The fixture was generated with Gaussian logit noise proportional to 1/n.
  # This is not the raw-proportion variance formula for a binomial survey.
  defp variance_weights(rows, field), do: Enum.map(rows, &(@reference_n / Map.fetch!(&1, field)))

  defp proportion(""), do: nil
  defp proportion(value), do: String.to_float(value)

  defp logit(nil), do: nil
  defp logit(p) when p > 0.0 and p < 1.0, do: :math.log(p / (1.0 - p))

  defp logit(p) do
    raise ArgumentError,
          "logit example requires proportions strictly between 0 and 1: #{inspect(p)}"
  end

  defp sigmoid(z) when z >= 0.0, do: 1.0 / (1.0 + :math.exp(-z))

  defp sigmoid(z) do
    ez = :math.exp(z)
    ez / (1.0 + ez)
  end

  defp measured_audience(%{put: nil}), do: nil
  defp measured_audience(%{share: nil}), do: nil
  defp measured_audience(row), do: row.put * row.share * row.universe

  defp score(forecast, actuals) do
    summary = Forecast.summary(forecast)

    observed =
      Enum.zip([actuals, summary.mean, summary.lower, summary.upper])
      |> Enum.reject(fn {actual, _, _, _} -> is_nil(actual) end)

    n = length(observed)

    if n == 0 do
      %{n: 0, mae: nil, interval_coverage: nil}
    else
      %{
        n: n,
        mae: Enum.sum(Enum.map(observed, fn {y, mean, _, _} -> abs(y - mean) end)) / n,
        interval_coverage:
          Enum.count(observed, fn {y, _, lower, upper} -> lower <= y and y <= upper end) / n
      }
    end
  end
end
