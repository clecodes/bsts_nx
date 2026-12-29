# Final test of closing days in BstsNx.PlaceStudy: passed

Run once on 2026-12-28 under `bench/place_study/closing_days/PROTOCOL.md`. The method and
rules were committed in fe6d4a8 before the values were downloaded, and the hashes of the data
in 6b0fa5a. Nothing was tuned afterwards.

- **Ranges:** 95% ranges held 93.7% of the time for Chicago bus routes that run Monday to
  Friday, and 94.8% for Austin parking zones that charge Monday to Saturday.
  That is slightly under the 95% they aim for; in the first test they were slightly over.
- **Detection:** effects of the promised size were detected 80.3% and 78.8% of the time,
  against a target of 80%.
- **The size of effect this data can show:** the median promise was 19% for bus routes and 60%
  for parking zones. A single parking zone takes so little money that only very large changes
  would show.

Limits: in both panels all places close on the same days. Places with different closing days
are covered by unit tests and one development panel only. Neither panel is shop sales.
Judgements overlap in time and share places, so 7,626 of them are worth far fewer independent
ones. Nothing was changed in this data on purpose, but real one-off events in it count as
errors. Detection was worked out by adding an effect of the promised size to each error, not by
observing real changes. 294 judgements had no answer, all of them parking
zones. In 285 there was a plan but no estimate, because too many days were missing near the
change. In the other 9 there were too few usable past periods to plan.

Full output of `report.py`:

7626 judgements, 294 without an answer.

Cells are coverage % / detection % (judgements), by the size promised as detectable.

| | median promise | up to 10% | 10-20% | 20-40% | over 40% | all |
|---|---|---|---|---|---|---|
| **all** | 37% | 92.2 / 77.9 (77) | 95.2 / 80.9 (2071) | 91.7 / 78.8 (2017) | 95.2 / 79.3 (3461) | 94.2 / 79.6 (7626) |
| panel cta_bus | 19% | 92.2 / 77.9 (77) | 95.2 / 80.9 (2071) | 92.0 / 79.9 (1546) | 92.1 / 77.6 (266) | 93.7 / 80.3 (3960) |
| panel austin_parking | 60% | - | - | 90.7 / 74.9 (471) | 95.4 / 79.4 (3195) | 94.8 / 78.8 (3666) |
| places 1 | 60% | - | 93.8 / 81.5 (400) | 94.6 / 80.5 (737) | 93.9 / 79.9 (1431) | 94.0 / 80.3 (2568) |
| places 3 | 37% | 87.5 / 81.2 (8) | 96.7 / 81.5 (986) | 88.5 / 74.8 (383) | 95.7 / 77.7 (1090) | 94.9 / 78.8 (2467) |
| places 5 | 35% | 92.8 / 77.5 (69) | 93.9 / 79.7 (685) | 90.7 / 79.0 (897) | 96.6 / 80.2 (940) | 93.7 / 79.6 (2591) |
| weeks 2 | 40% | 90.6 / 73.4 (32) | 95.1 / 81.4 (731) | 92.0 / 80.9 (550) | 93.8 / 78.9 (1314) | 93.8 / 79.9 (2627) |
| weeks 4 | 36% | 91.7 / 79.2 (36) | 95.1 / 81.0 (715) | 88.9 / 79.5 (696) | 95.0 / 79.1 (1102) | 93.3 / 79.8 (2549) |
| weeks 8 | 36% | 100.0 / 88.9 (9) | 95.4 / 80.2 (625) | 94.0 / 76.6 (771) | 97.0 / 79.9 (1045) | 95.7 / 79.0 (2450) |

| Rule | Value | Holds |
|---|---|---|
| covered, mean of the two panels, 93-100% | 94.3 | yes |
| detected, mean of the two panels, 76-93% | 79.5 | yes |
| covered, cta_bus, at least 89% | 93.7 | yes |
| detected, cta_bus, at least 70% | 80.3 | yes |
| plans later answered, cta_bus, at least 85% | 100.0 | yes |
| a rise detected, cta_bus, at least 65% | 79.2 | yes |
| a fall detected, cta_bus, at least 65% | 81.3 | yes |
| judgements, cta_bus, 2 weeks, at least 300 | 1380.0 | yes |
| judgements, cta_bus, 4 weeks, at least 300 | 1320.0 | yes |
| judgements, cta_bus, 8 weeks, at least 300 | 1260.0 | yes |
| judgements, cta_bus, at least 1500 | 3960.0 | yes |
| covered, austin_parking, at least 89% | 94.8 | yes |
| detected, austin_parking, at least 70% | 78.8 | yes |
| plans later answered, austin_parking, at least 85% | 92.8 | yes |
| a rise detected, austin_parking, at least 65% | 81.8 | yes |
| a fall detected, austin_parking, at least 65% | 75.9 | yes |
| judgements, austin_parking, 2 weeks, at least 300 | 1247.0 | yes |
| judgements, austin_parking, 4 weeks, at least 300 | 1229.0 | yes |
| judgements, austin_parking, 8 weeks, at least 300 | 1190.0 | yes |
| judgements, austin_parking, at least 1500 | 3666.0 | yes |
| judgements promising 30% or less, at least 200 | 3223.0 | yes |
| covered, those judgements, at least 90% | 93.9 | yes |
| detected, those judgements, at least 72% | 80.3 | yes |

Result: PASS
