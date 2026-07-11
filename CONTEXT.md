# Bayesian Structural Time Series

This context describes the statistical model language shared by BstsNx filtering, sampling, forecasting, and causal-inference workflows.

## Language

**Observation Schedule**:
The time-indexed rule that maps a latent state into an expected observation. It may remain constant or vary by time step, and must cover every period where inference or projection is requested.
_Avoid_: H normalization, observation-matrix shape handling

**MCMC Fit**:
A model-bound collection of posterior draws produced from normalized observations by one sampler family. Forecasts, anomaly scores, convergence judgments, and counterfactual effects are downstream interpretations, not part of the fit.
_Avoid_: sampler setup, Gibbs result
