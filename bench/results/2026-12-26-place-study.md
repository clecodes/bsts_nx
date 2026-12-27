# Final test of BstsNx.PlaceStudy: passed

Run once on 2026-12-26 under `bench/place_study/PROTOCOL.md`. The method and rules were
committed in 25a443c before the values were downloaded, and the hashes of the data in
the commit after it. Nothing was tuned afterwards.

- **Ranges:** 95% ranges held 97.6% of the time in Melbourne and 96.3% in New York.
- **Detection:** effects of the promised size were detected 82.0% and 81.9% of the time,
  against a target of 80%.
- **The size of effect this data can show** varies a lot: the median promise was 9% in New
  York, 19% for the Chicago stations and 22% in Melbourne.

Limits: all three panels count people moving about cities. Judgements overlap in time and
share places, so 8,914 of them are worth far fewer independent ones. Nothing was changed
in this data on purpose, but real one-off events in it count as errors. Detection was
worked out by adding an effect of the promised size to each error, not by observing real
changes. 626 judgements had no answer. In 414, all in New York and
Melbourne, there was a plan but no estimate, because too many days were missing near the
change. In the other 212, mostly Chicago, there were too few usable past periods to plan;
days with a count of zero, such as station closures, count as missing.

A second review before the run found two weaknesses that were left in and are part of
what was tested. When several comparison places stop reporting the same weekday at once,
the filled-in values can be slightly off. When comparison places differ hugely in how much
they vary, the weights may stop short of the best fit.

Full output of `report.py --final`:

8914 judgements, 626 without an answer.

Cells are coverage % / detection % (judgements), by the size promised as detectable.

| | median promise | up to 10% | 10-20% | 20-40% | over 40% | all |
|---|---|---|---|---|---|---|
| **all** | 16% | 96.9 / 82.9 (2152) | 96.3 / 83.7 (4040) | 98.2 / 86.2 (2224) | 99.6 / 87.4 (498) | 97.1 / 84.3 (8914) |
| panel melbourne | 22% | - | 96.3 / 80.2 (643) | 98.4 / 82.6 (668) | 99.5 / 85.6 (209) | 97.6 / 82.0 (1520) |
| panel mta_complexes | 9% | 96.9 / 82.9 (2128) | 95.4 / 80.6 (1330) | 94.3 / 79.0 (174) | - | 96.3 / 81.9 (3632) |
| panel cta_second | 19% | 95.8 / 81.2 (24) | 96.9 / 86.7 (2067) | 98.6 / 88.9 (1382) | 99.7 / 88.8 (289) | 97.7 / 87.7 (3762) |
| places 1 | 19% | 97.4 / 81.3 (469) | 93.7 / 82.1 (1277) | 97.5 / 84.4 (864) | 99.5 / 87.1 (418) | 96.2 / 83.3 (3028) |
| places 3 | 15% | 97.1 / 84.5 (736) | 96.6 / 82.6 (1271) | 98.5 / 89.0 (715) | 100.0 / 89.1 (69) | 97.3 / 84.9 (2791) |
| places 5 | 14% | 96.5 / 82.4 (947) | 98.2 / 85.9 (1492) | 98.9 / 85.7 (645) | 100.0 / 90.9 (11) | 97.8 / 84.8 (3095) |
| weeks 2 | 15% | 97.2 / 84.4 (679) | 96.2 / 84.3 (1547) | 98.2 / 85.0 (734) | 99.4 / 88.1 (168) | 97.1 / 84.7 (3128) |
| weeks 4 | 15% | 96.0 / 82.5 (752) | 95.8 / 83.4 (1404) | 97.7 / 86.6 (666) | 99.4 / 86.6 (160) | 96.5 / 84.0 (2982) |
| weeks 8 | 17% | 97.6 / 81.9 (721) | 97.1 / 83.1 (1089) | 98.5 / 87.1 (824) | 100.0 / 87.6 (170) | 97.8 / 84.2 (2804) |
| melbourne, 1 places, 2 weeks | 27% | - | 92.2 / 82.0 (64) | 95.9 / 81.8 (74) | 98.2 / 87.3 (55) | 95.3 / 83.4 (193) |
| melbourne, 1 places, 4 weeks | 28% | - | 96.0 / 79.0 (50) | 97.1 / 79.0 (69) | 100.0 / 85.8 (53) | 97.7 / 81.1 (172) |
| melbourne, 1 places, 8 weeks | 31% | - | 100.0 / 100.0 (5) | 98.0 / 78.5 (100) | 100.0 / 83.7 (49) | 98.7 / 80.8 (154) |
| melbourne, 3 places, 2 weeks | 20% | - | 91.5 / 81.4 (94) | 98.5 / 82.3 (65) | 100.0 / 85.0 (20) | 95.0 / 82.1 (179) |
| melbourne, 3 places, 4 weeks | 20% | - | 94.9 / 81.6 (79) | 100.0 / 84.4 (61) | 100.0 / 79.2 (12) | 97.4 / 82.6 (152) |
| melbourne, 3 places, 8 weeks | 22% | - | 98.0 / 80.0 (50) | 100.0 / 84.6 (65) | 100.0 / 90.0 (20) | 99.3 / 83.7 (135) |
| melbourne, 5 places, 2 weeks | 18% | - | 99.2 / 80.0 (120) | 98.7 / 83.3 (78) | - | 99.0 / 81.3 (198) |
| melbourne, 5 places, 4 weeks | 19% | - | 99.1 / 80.5 (110) | 97.1 / 85.3 (68) | - | 98.3 / 82.3 (178) |
| melbourne, 5 places, 8 weeks | 21% | - | 97.2 / 74.6 (71) | 100.0 / 85.2 (88) | - | 98.7 / 80.5 (159) |
| mta_complexes, 1 places, 2 weeks | 14% | 96.7 / 82.8 (122) | 94.7 / 84.7 (225) | 96.6 / 81.0 (87) | - | 95.6 / 83.4 (434) |
| mta_complexes, 1 places, 4 weeks | 11% | 97.1 / 80.7 (171) | 90.8 / 78.5 (195) | 94.5 / 80.0 (55) | - | 93.8 / 79.6 (421) |
| mta_complexes, 1 places, 8 weeks | 11% | 98.3 / 81.0 (176) | 94.6 / 80.0 (205) | 84.2 / 68.4 (19) | - | 95.8 / 79.9 (400) |
| mta_complexes, 3 places, 2 weeks | 9% | 98.4 / 86.7 (245) | 97.7 / 79.0 (131) | 90.9 / 72.7 (11) | - | 97.9 / 83.7 (387) |
| mta_complexes, 3 places, 4 weeks | 9% | 96.4 / 84.3 (251) | 94.7 / 75.8 (132) | 100.0 / 100.0 (2) | - | 95.8 / 81.4 (385) |
| mta_complexes, 3 places, 8 weeks | 9% | 96.5 / 82.5 (226) | 97.8 / 77.0 (139) | - | - | 97.0 / 80.4 (365) |
| mta_complexes, 5 places, 2 weeks | 9% | 96.6 / 83.2 (292) | 95.5 / 82.5 (134) | - | - | 96.2 / 83.0 (426) |
| mta_complexes, 5 places, 4 weeks | 8% | 95.1 / 82.2 (326) | 98.9 / 85.1 (94) | - | - | 96.0 / 82.9 (420) |
| mta_complexes, 5 places, 8 weeks | 8% | 98.1 / 82.0 (319) | 100.0 / 84.0 (75) | - | - | 98.5 / 82.4 (394) |
| cta_second, 1 places, 2 weeks | 20% | - | 94.4 / 84.4 (215) | 100.0 / 87.3 (142) | 100.0 / 87.5 (80) | 97.3 / 85.9 (437) |
| cta_second, 1 places, 4 weeks | 20% | - | 93.8 / 83.3 (209) | 98.4 / 89.9 (124) | 98.8 / 87.1 (85) | 96.2 / 86.0 (418) |
| cta_second, 1 places, 8 weeks | 23% | - | 93.6 / 81.2 (109) | 97.9 / 88.9 (194) | 100.0 / 89.1 (96) | 97.2 / 86.8 (399) |
| cta_second, 3 places, 2 weeks | 18% | 100.0 / 85.0 (10) | 96.9 / 86.6 (228) | 98.8 / 89.9 (168) | 100.0 / 100.0 (8) | 97.8 / 88.2 (414) |
| cta_second, 3 places, 4 weeks | 19% | 100.0 / 75.0 (4) | 96.9 / 86.4 (224) | 97.5 / 92.0 (162) | 100.0 / 100.0 (6) | 97.2 / 88.8 (396) |
| cta_second, 3 places, 8 weeks | 20% | - | 98.5 / 86.3 (194) | 98.3 / 92.0 (181) | 100.0 / 100.0 (3) | 98.4 / 89.2 (378) |
| cta_second, 5 places, 2 weeks | 15% | 90.0 / 80.0 (10) | 98.5 / 88.1 (336) | 98.2 / 83.9 (109) | 100.0 / 100.0 (5) | 98.3 / 87.1 (460) |
| cta_second, 5 places, 4 weeks | 16% | - | 98.1 / 89.2 (311) | 98.4 / 84.8 (125) | 100.0 / 87.5 (4) | 98.2 / 88.0 (440) |
| cta_second, 5 places, 8 weeks | 19% | - | 97.9 / 89.8 (241) | 100.0 / 88.7 (177) | 100.0 / 75.0 (2) | 98.8 / 89.3 (420) |

| Rule | Value | Holds |
|---|---|---|
| covered, mean of the two new sources, 93-100% | 96.9 | yes |
| detected, mean of the two new sources, 76-93% | 81.9 | yes |
| covered, melbourne, at least 89% | 97.6 | yes |
| detected, melbourne, at least 70% | 82.0 | yes |
| plans later answered, melbourne, at least 85% | 93.8 | yes |
| covered, mta_complexes, at least 89% | 96.3 | yes |
| detected, mta_complexes, at least 70% | 81.9 | yes |
| plans later answered, mta_complexes, at least 85% | 92.0 | yes |
| covered, cta_second, at least 89% | 97.7 | yes |
| detected, cta_second, at least 70% | 87.7 | yes |
| plans later answered, cta_second, at least 85% | 100.0 | yes |
| judgements promising 20% or less in the new sources, at least 200 | 4101.0 | yes |
| covered, those judgements, at least 90% | 96.3 | yes |
| detected, those judgements, at least 72% | 81.7 | yes |

Result: PASS
