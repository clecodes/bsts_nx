# Bayesian Structural Time Series

This context describes the statistical model language shared by BstsNx filtering, sampling, forecasting, and causal-inference workflows.

## Language

**Observation Schedule**:
The time-indexed rule that maps a latent state into an expected observation. It may remain constant or vary by time step, and must cover every period where inference or projection is requested.
_Avoid_: H normalization, observation-matrix shape handling
