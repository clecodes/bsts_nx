# Roadmap

Updated 2026-12-29.

**BstsNx measures the effect of a change you couldn't A/B test, and says plainly when the
data can't tell.** You change something at a few stores, or launch a campaign, and want to
know what it did. BstsNx says beforehand how small an effect your data could detect, and
afterwards how large the effect plausibly was. It runs inside an Elixir application.

The next step is to use it on a real decision outside this project. No new modelling
features are planned until that has happened.

One exception so far: `BstsNx.EventForecast`, which estimates one upcoming event from similar
past events, was added in December 2026 because a real use needed it, along with
`BstsNx.EventBacktest` to check its ranges. TV audience forecasting as a whole stays parked.

## What we know so far

| Question | Answer | Evidence |
|---|---|---|
| Can it plan and estimate a change made at some places and not others? | Yes, on counts of people moving around cities. In one test on two new sources, 95% ranges held 97.6% and 96.3% of the time, and effects of the promised size were detected 82% of the time. Other data is untested to that standard. | [Place study](../bench/results/2026-12-26-place-study.md) |
| Does that work for places that close one or two days a week? | Yes, when they close on the same days. In one test on weekday bus routes and parking zones, 95% ranges held 93.7% and 94.8% of the time, and effects of the promised size were detected 80.3% and 78.8% of the time. | [Closing days](../bench/results/2026-12-28-place-study-closing-days.md) |
| Can one analysis give a yes or no about a 10% effect after 28 days? | Mostly not. Only 1.9% of windows could be judged with one series, 12.2% with comparison places and 23.1% with five places changed together. The feature was not released. | [Verdict study](../bench/verdict/README.md) |
| Can you check a running change every day? | Only as a prompt to look closer. False alarms were 9.7% against a target of 5%. | [Placebo audit, second run](../bench/placebo_audit/CONFIRMATION.md) |

So the library gives an effect and a range, not a verdict, and changes made at some places
are the case it handles best.

## Now

**Run one real case.** `PlaceStudy` was released in 0.7.0 and has a
[demo page](https://bsts-nx.fly.dev/demos/places) on the showcase site, where you can also
[check your own data](https://bsts-nx.fly.dev/check) before a change. The case needs:

- daily counts from about 10 or more similar places, with at least 15 months of history
- a change at only some of them, with at least three more unchanged places than changed
- someone who will use the answer

The method and date are agreed before anyone looks at the result, and the result is
written up whatever it says.

## Next, depending on what the real case shows

- **If the ranges don't hold on that kind of data,** find out why before adding anything.
- **If the data is hard to get into shape,** build the import and checking steps the
  partner needed.
- **If the answer is useful but hard to explain,** build the report they wanted.
- **If detectable effects are too large to be useful,** look at better comparison methods,
  again tested once on data not used to build them.

## How claims are made

- Rules are written and committed before the final data is downloaded.
- The final test is run once. Nothing is tuned afterwards.
- Failures are published next to successes.
- Documentation gives the measured figures and says what kind of data they came from.

## Parked

These are not planned. Existing code for them stays supported.

- **TV audience forecasting**, outside forecast providers such as TimesFM, sports
  scenarios and makegood optimisation. The full plan from September 2026 is in the
  [parked TV forecasting roadmap](internal/tv-forecasting-roadmap.md).
- **Several observed series in one structured model.** It is a large piece of work and no
  user has asked for it.
- **New model components**, such as holidays or autoregression inside `ModelSpec`.
- **Tightening daily monitoring** to its 5% target.

A real user with a real need is the reason to take one of these up.

## What 1.0 would need

- At least one published real case, run by the rules above.
- The main functions unchanged through at least one minor release.
- A written policy on supported versions and deprecations.
