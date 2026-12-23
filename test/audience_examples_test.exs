Code.require_file("../examples/support/audience_workflow.exs", __DIR__)

defmodule BstsNx.AudienceExamplesTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias BstsNx.Forecast
  alias Examples.AudienceWorkflow

  @fit_options [num_samples: 6, burn_in: 3]
  @scenarios_path Path.expand("../examples/delivery_scenarios.exs", __DIR__)

  setup_all do
    rows = AudienceWorkflow.load_data()
    result = AudienceWorkflow.run(Keyword.put(@fit_options, :rows, rows))

    %{rows: rows, result: result}
  end

  test "prepares a chronological split without dropping missing measurements", %{rows: rows} do
    prepared = AudienceWorkflow.prepare(rows)

    assert length(prepared.training) == 56
    assert length(prepared.holdout) == 14
    assert prepared.training ++ prepared.holdout == rows
    assert List.last(prepared.training).date == ~D[2026-07-26]
    assert hd(prepared.holdout).date == ~D[2026-07-27]
    assert Nx.shape(prepared.training_x) == {56, 3}
    assert Nx.shape(prepared.future_x) == {14, 3}

    missing_put = Enum.find(prepared.training, &(&1.date == ~D[2026-06-19]))
    missing_share = Enum.find(prepared.training, &(&1.date == ~D[2026-07-10]))
    assert missing_put.put == nil
    assert is_number(missing_put.share)
    assert missing_share.share == nil
    assert is_number(missing_share.put)

    assert_raise ArgumentError, ~r/consecutive dates in ascending order/, fn ->
      AudienceWorkflow.prepare(Enum.reverse(rows))
    end
  end

  test "fitted component paths align and produce bounded audience paths", %{result: result} do
    for forecast <- [result.put_forecast, result.share_forecast, result.audience] do
      assert forecast.horizon == length(result.holdout)
      assert forecast.num_draws == @fit_options[:num_samples]
      assert Nx.shape(forecast.draws) == {6, 14}
    end

    for forecast <- [result.put_forecast, result.share_forecast],
        value <- Nx.to_flat_list(forecast.draws) do
      assert is_number(value) and value >= 0.0 and value <= 1.0
    end

    universes = Enum.map(result.holdout, & &1.universe)

    for path <- Forecast.draws_to_lists(result.audience),
        {audience, universe} <- Enum.zip(path, universes) do
      assert is_number(audience) and audience >= 0.0 and audience <= universe
    end
  end

  test "delivery sums each complete audience path using the matching day's spot count", %{
    result: result
  } do
    spots = Enum.map(result.holdout, & &1.spots)

    hand_totals =
      result.audience
      |> Forecast.draws_to_lists()
      |> Enum.map(fn path ->
        path
        |> Enum.zip(spots)
        |> Enum.reduce(0.0, fn {audience, spot_count}, total ->
          total + audience * spot_count
        end)
      end)

    delivery_totals = result.risk.delivery_forecast |> Forecast.draws_to_lists() |> List.flatten()
    assert length(delivery_totals) == length(hand_totals)

    for {actual, expected} <- Enum.zip(delivery_totals, hand_totals) do
      assert_in_delta actual, expected, 1.0e-6
    end

    assert_in_delta result.risk.expected_delivery,
                    Enum.sum(hand_totals) / length(hand_totals),
                    1.0e-6

    assert_in_delta result.makegood_units, result.risk.expected_shortfall / 100_000, 1.0e-10
  end

  test "held-out responses change evaluation metrics without leaking into forecast paths", %{
    rows: rows,
    result: original
  } do
    altered_rows =
      rows
      |> Enum.with_index()
      |> Enum.map(fn {row, index} ->
        if index < 56, do: row, else: %{row | put: 0.95, share: 0.85}
      end)

    altered = AudienceWorkflow.run(Keyword.put(@fit_options, :rows, altered_rows))

    for field <- [:put_forecast, :share_forecast, :audience] do
      assert Forecast.draws_to_lists(Map.fetch!(altered, field)) ==
               Forecast.draws_to_lists(Map.fetch!(original, field))
    end

    assert Forecast.draws_to_lists(altered.risk.delivery_forecast) ==
             Forecast.draws_to_lists(original.risk.delivery_forecast)

    assert altered.risk.expected_delivery == original.risk.expected_delivery

    for field <- [:put, :share, :measured_audience] do
      original_score = Map.fetch!(original.holdout_metrics, field)
      altered_score = Map.fetch!(altered.holdout_metrics, field)
      assert original_score.n == 14
      assert altered_score.n == 14
      refute altered_score.mae == original_score.mae
    end
  end

  test "the executable dependence example reproduces its hand-computed scenarios" do
    test_process = self()

    capture_io(fn ->
      {_result, bindings} = Code.eval_file(@scenarios_path)
      send(test_process, {:delivery_scenario_bindings, bindings})
    end)

    assert_receive {:delivery_scenario_bindings, bindings}
    aligned = Keyword.fetch!(bindings, :aligned_risk)
    independent = Keyword.fetch!(bindings, :independent_risk)

    assert_in_delta aligned.expected_delivery, 189_000.0, 1.0e-6
    assert aligned.underdelivery_probability == 0.5
    assert_in_delta independent.expected_delivery, 165_375.0, 1.0e-6
    assert independent.underdelivery_probability == 0.75
    assert_in_delta Keyword.fetch!(bindings, :sum_marginal_lower), 63_000.0, 1.0e-6
    assert_in_delta aligned.lower_delivery, 183_000.0, 1.0e-6
  end
end
