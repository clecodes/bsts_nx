defmodule BstsNx.MixProject do
  use Mix.Project

  @version "0.9.0"

  @moduledoc """
  Mix project for the **BstsNx** library.  This project provides
  foundational components for building Bayesian Structural Time
  Series (BSTS) models in pure Elixir using the Nx numerical
  library.  It includes a Kalman filter implementation and a
  Gibbs sampler skeleton for state-space models.
  """

  def project do
    [
      app: :bsts_nx,
      version: @version,
      elixir: "~> 1.19",
      name: "BstsNx",
      description: description(),
      package: package(),
      source_url: "https://github.com/clecodes/bsts_nx",
      homepage_url: "https://github.com/clecodes/bsts_nx",
      docs: docs(),
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # Nx provides numerical computing primitives used throughout the library.
      {:nx, "~> 1.1"},
      {:emlx, "~> 0.6.0", optional: true},
      {:exla, "~> 1.1", optional: true},
      {:xla, "~> 0.11.0", optional: true},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      {:stream_data, "~> 1.0", only: [:test, :dev]}
    ]
  end

  defp description do
    "Bayesian Structural Time Series for Elixir/Nx: causal impact, forecasting, attribution, and validation."
  end

  defp package do
    [
      licenses: ["LGPL-2.1-only"],
      maintainers: ["Cleveland Software LLC"],
      links: %{
        "GitHub" => "https://github.com/clecodes/bsts_nx",
        "Docs" => "https://hexdocs.pm/bsts_nx"
      },
      files: [
        "lib",
        "docs/overview.md",
        "docs/getting-started.md",
        "docs/core-modeling.md",
        "docs/causal-inference-and-attribution.md",
        "docs/forecasting-and-applications.md",
        "docs/audience-forecasting-workflow.md",
        "docs/synthetic-data-and-validation.md",
        "docs/module-reference.md",
        "docs/components.md",
        "docs/causal-impact.md",
        "examples",
        "CHANGELOG.md",
        "mix.exs",
        "README.md",
        "LICENSE"
      ],
      keywords: [
        "bsts",
        "bayesian",
        "time-series",
        "causal-inference",
        "forecasting",
        "kalman-filter",
        "mcmc",
        "attribution",
        "nx",
        "elixir"
      ]
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      extras: [
        "README.md",
        "CHANGELOG.md",
        "docs/overview.md",
        "docs/getting-started.md",
        "docs/core-modeling.md",
        "docs/causal-inference-and-attribution.md",
        "docs/forecasting-and-applications.md",
        "docs/audience-forecasting-workflow.md",
        "docs/synthetic-data-and-validation.md",
        "docs/module-reference.md",
        "docs/components.md",
        "docs/causal-impact.md"
      ],
      groups_for_extras: [
        Guides: [
          "CHANGELOG.md",
          "docs/overview.md",
          "docs/getting-started.md",
          "docs/core-modeling.md",
          "docs/causal-inference-and-attribution.md",
          "docs/forecasting-and-applications.md",
          "docs/audience-forecasting-workflow.md",
          "docs/synthetic-data-and-validation.md",
          "docs/module-reference.md",
          "docs/components.md",
          "docs/causal-impact.md"
        ]
      ],
      groups_for_modules: [
        "Top-Level": [
          BstsNx
        ],
        "Core Modeling": [
          BstsNx.KalmanFilter,
          BstsNx.Smoother,
          BstsNx.GibbsSampler,
          BstsNx.Posterior,
          BstsNx.StateSpace,
          BstsNx.Components,
          BstsNx.ModelSpec,
          BstsNx.Distributions,
          BstsNx.ModelBuilder
        ],
        "Causal Inference": [
          BstsNx.CausalImpact,
          BstsNx.CounterfactualStudy,
          BstsNx.ExperimentPlanner,
          BstsNx.InterventionAnalysis,
          BstsNx.Operational,
          BstsNx.Pipeline,
          BstsNx.PlaceStudy,
          BstsNx.RollingBaseline,
          BstsNx.SpotAttributor,
          BstsNx.ShapleyAllocator,
          BstsNx.CovariateSelection,
          BstsNx.Diagnostics,
          BstsNx.Validation,
          BstsNx.Execution,
          BstsNx.RSidecar
        ],
        Forecasting: [
          BstsNx.Forecast,
          BstsNx.Forecaster,
          BstsNx.EventForecast,
          BstsNx.EventBacktest,
          BstsNx.ObservationWeights,
          BstsNx.BCT.ARForecaster
        ],
        Applications: [
          BstsNx.Applications.TVAttribution,
          BstsNx.Applications.MarketingLift,
          BstsNx.Applications.DemandForecaster,
          BstsNx.Applications.AnomalyDetector,
          BstsNx.Applications.PolicyEvaluator,
          BstsNx.Applications.AudienceForecast,
          BstsNx.Applications.MakegoodRisk
        ],
        "Synthetic Data": [
          BstsNx.Synthetic.Generator,
          BstsNx.Synthetic.Scenarios,
          BstsNx.Synthetic.Adstock
        ]
      ],
      nest_modules_by_prefix: [
        BstsNx.Applications,
        BstsNx.BCT,
        BstsNx.Synthetic
      ]
    ]
  end

  defp aliases do
    [
      "bench.optimize": ["run bench/optimize_plan.exs"],
      "bench.structured_backends": ["run bench/structured_backend_benchmark.exs"],
      "bench.gibbs_fusion": ["run bench/gibbs_fusion_benchmark.exs"]
    ]
  end
end
