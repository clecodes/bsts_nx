# Bayesian Structural Time Series

This context describes the statistical model language shared by BstsNx filtering, sampling, forecasting, and causal-inference workflows.

## Language

**Observation Schedule**:
The time-indexed rule that maps a latent state into an expected observation. It may remain constant or vary by time step, and must cover every period where inference or projection is requested.
_Avoid_: H normalization, observation-matrix shape handling

**MCMC Fit**:
A model-bound collection of posterior draws produced from normalized observations by one sampler family. Forecasts, anomaly scores, convergence judgments, and counterfactual effects are downstream interpretations, not part of the fit.
_Avoid_: sampler setup, Gibbs result

**Counterfactual Study**:
An explicitly mode-bound request to compare an observed post-period with the outcome expected from a chosen model and pre-period. Its result carries tagged posterior or moment evidence, so downstream attribution never infers the engine from a missing value.
_Avoid_: pipeline mode branch, nil impact discriminator

**Posterior**:
The interpreted view of one or more retained sampler chains: raw draws plus canonical parameter traces, summaries, inclusion probabilities, and convergence judgments under an explicit policy.
_Avoid_: Gibbs result map, manual variance trace extraction
