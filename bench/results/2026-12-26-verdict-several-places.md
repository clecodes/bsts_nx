# Several places changed together: full output

From `bench/verdict/comparison/several.py`, protocol commit 0326f62, on the panels
whose checksums are in `bench/verdict/comparison/FEASIBILITY.md`.

### 3 places changed together

| panel | method | answerable 10% | coverage | wrong | answerable 20% | coverage | wrong | coverage, all | median s % | rmse % |
|---|---|---|---|---|---|---|---|---|---|---|
| cta | none | 0.0% | - (0/0) | 0 | 0.5% | 50.0% (1/2) | 0 | 92.5% | 13.0 | 12.6 |
| cta | equal | 12.0% | 88.7% (47/53) | 0 | 58.9% | 95.0% (246/259) | 0 | 96.8% | 5.5 | 4.8 |
| cta | weighted | 46.8% | 90.8% (187/206) | 0 | 79.5% | 92.6% (324/350) | 0 | 94.1% | 3.1 | 4.5 |
| cta | equal_drift | 7.0% | 90.3% (28/31) | 0 | 46.4% | 92.6% (189/204) | 0 | 96.6% | 6.0 | 6.9 |
| cta | weighted_drift | 45.0% | 90.9% (180/198) | 0 | 79.5% | 93.1% (326/350) | 0 | 94.5% | 3.2 | 6.1 |
| nyc_bikes | none | 0.0% | - (0/0) | 0 | 0.0% | - (0/0) | 0 | 99.1% | 36.0 | 37.3 |
| nyc_bikes | equal | 0.0% | - (0/0) | 0 | 8.2% | 81.8% (27/33) | 0 | 94.8% | 11.8 | 14.1 |
| nyc_bikes | weighted | 4.3% | 84.2% (16/19) | 0 | 18.4% | 87.3% (69/79) | 0 | 93.3% | 10.7 | 11.4 |
| nyc_bikes | equal_drift | 0.0% | - (0/0) | 0 | 3.2% | 78.6% (11/14) | 0 | 97.0% | 13.2 | 15.7 |
| nyc_bikes | weighted_drift | 2.7% | 75.0% (9/12) | 0 | 16.8% | 90.5% (67/74) | 0 | 95.7% | 11.0 | 12.3 |
| bdg2 | none | 0.0% | - (0/0) | 0 | 15.6% | 83.3% (20/24) | 0 | 93.7% | 8.9 | 8.4 |
| bdg2 | equal | 1.7% | 100.0% (3/3) | 0 | 22.2% | 97.4% (37/38) | 0 | 96.8% | 6.7 | 7.5 |
| bdg2 | weighted | 2.2% | 100.0% (3/3) | 0 | 30.6% | 100.0% (50/50) | 0 | 98.4% | 7.1 | 6.8 |
| bdg2 | equal_drift | 1.7% | 66.7% (2/3) | 0 | 15.0% | 96.3% (26/27) | 0 | 96.8% | 8.1 | 8.7 |
| bdg2 | weighted_drift | 2.8% | 100.0% (5/5) | 0 | 21.1% | 100.0% (35/35) | 0 | 99.2% | 7.8 | 7.5 |
| pooled | none | 0.0% | - (0/0) | 0 | 2.8% | 80.8% (21/26) | 0 | 95.1% | 15.3 | 24.5 |
| pooled | equal | 5.3% | 89.3% (50/56) | 0 | 31.6% | 93.9% (310/330) | 0 | 96.1% | 7.7 | 9.6 |
| pooled | weighted | 21.6% | 90.4% (206/228) | 0 | 45.8% | 92.5% (443/479) | 0 | 94.4% | 5.5 | 8.0 |
| pooled | equal_drift | 3.2% | 88.2% (30/34) | 0 | 23.1% | 92.2% (226/245) | 0 | 96.8% | 9.0 | 11.2 |
| pooled | weighted_drift | 20.3% | 90.2% (194/215) | 0 | 43.6% | 93.2% (428/459) | 0 | 95.6% | 5.7 | 9.0 |

Weighted at 10%:
- cta: 22 start dates; answerable 46.8% (42-51%), covered 90.8% (84-96%): pass. Averaging cut s to 0.58 of one place's; 0.58 if the noise were unrelated.
- nyc_bikes: 22 start dates; answerable 4.3% (2-6%), covered 84.2% (64-100%): fail. Averaging cut s to 0.56 of one place's; 0.58 if the noise were unrelated.
- bdg2: 9 start dates; answerable 2.2% (1-4%), covered 100.0% (100-100%): fail. Averaging cut s to 0.56 of one place's; 0.58 if the noise were unrelated.

### 5 places changed together

| panel | method | answerable 10% | coverage | wrong | answerable 20% | coverage | wrong | coverage, all | median s % | rmse % |
|---|---|---|---|---|---|---|---|---|---|---|
| cta | none | 0.0% | - (0/0) | 0 | 1.4% | 16.7% (1/6) | 0 | 88.9% | 13.5 | 12.3 |
| cta | equal | 18.6% | 90.2% (74/82) | 0 | 61.4% | 95.9% (259/270) | 0 | 97.5% | 4.5 | 3.9 |
| cta | weighted | 52.7% | 94.0% (218/232) | 0 | 85.0% | 94.4% (353/374) | 0 | 95.2% | 2.9 | 3.8 |
| cta | equal_drift | 9.1% | 87.5% (35/40) | 0 | 50.2% | 97.3% (215/221) | 0 | 98.6% | 5.7 | 6.4 |
| cta | weighted_drift | 47.7% | 92.4% (194/210) | 0 | 79.5% | 94.6% (331/350) | 0 | 95.7% | 3.2 | 5.7 |
| nyc_bikes | none | 0.0% | - (0/0) | 0 | 0.0% | - (0/0) | 0 | 99.1% | 36.3 | 38.6 |
| nyc_bikes | equal | 0.2% | 0.0% (0/1) | 0 | 10.5% | 69.6% (32/46) | 0 | 94.0% | 10.8 | 13.7 |
| nyc_bikes | weighted | 1.8% | 75.0% (6/8) | 0 | 19.8% | 77.6% (66/85) | 0 | 93.8% | 9.1 | 9.7 |
| nyc_bikes | equal_drift | 0.0% | - (0/0) | 0 | 5.2% | 73.9% (17/23) | 0 | 95.2% | 12.2 | 15.1 |
| nyc_bikes | weighted_drift | 0.2% | 0.0% (0/1) | 0 | 14.1% | 80.6% (50/62) | 0 | 94.7% | 9.7 | 10.5 |
| bdg2 | none | 0.0% | - (0/0) | 0 | 16.7% | 96.6% (28/29) | 0 | 99.4% | 7.7 | 6.5 |
| bdg2 | equal | 3.3% | 80.0% (4/5) | 0 | 37.8% | 92.5% (62/67) | 0 | 97.0% | 6.5 | 5.8 |
| bdg2 | weighted | 2.8% | 100.0% (5/5) | 0 | 33.9% | 94.9% (56/59) | 0 | 98.2% | 6.6 | 5.4 |
| bdg2 | equal_drift | 1.7% | 100.0% (3/3) | 0 | 28.9% | 94.0% (47/50) | 0 | 98.2% | 7.1 | 6.6 |
| bdg2 | weighted_drift | 2.2% | 50.0% (2/4) | 0 | 26.1% | 88.9% (40/45) | 0 | 97.0% | 7.2 | 5.8 |
| pooled | none | 0.0% | - (0/0) | 0 | 3.4% | 82.9% (29/35) | 0 | 94.8% | 17.0 | 26.3 |
| pooled | equal | 8.4% | 88.6% (78/88) | 0 | 36.2% | 92.2% (353/383) | 0 | 96.0% | 7.7 | 9.5 |
| pooled | weighted | 23.1% | 93.5% (229/245) | 0 | 49.2% | 91.7% (475/518) | 0 | 95.1% | 5.9 | 7.1 |
| pooled | equal_drift | 4.1% | 88.4% (38/43) | 0 | 27.9% | 94.9% (279/294) | 0 | 97.1% | 8.7 | 10.9 |
| pooled | weighted_drift | 20.3% | 91.2% (196/215) | 0 | 43.3% | 92.1% (421/457) | 0 | 95.5% | 6.5 | 8.0 |

Weighted at 10%:
- cta: 22 start dates; answerable 52.7% (48-57%), covered 94.0% (91-96%): pass. Averaging cut s to 0.47 of one place's; 0.45 if the noise were unrelated.
- nyc_bikes: 22 start dates; answerable 1.8% (1-3%), covered 75.0% (33-100%): fail. Averaging cut s to 0.50 of one place's; 0.45 if the noise were unrelated.
- bdg2: 9 start dates; answerable 2.8% (0-6%), covered 100.0% (100-100%): fail. Averaging cut s to 0.52 of one place's; 0.45 if the noise were unrelated.

passes: ['cta']; go: False

### 8 places changed together

| panel | method | answerable 10% | coverage | wrong | answerable 20% | coverage | wrong | coverage, all | median s % | rmse % |
|---|---|---|---|---|---|---|---|---|---|---|
| cta | none | 0.0% | - (0/0) | 0 | 0.2% | 0.0% (0/1) | 0 | 88.6% | 13.9 | 12.5 |
| cta | equal | 35.2% | 94.8% (147/155) | 0 | 65.5% | 96.9% (279/288) | 0 | 98.0% | 3.8 | 3.1 |
| cta | weighted | 58.2% | 96.5% (247/256) | 0 | 87.0% | 96.9% (371/383) | 0 | 97.3% | 2.7 | 3.1 |
| cta | equal_drift | 20.9% | 96.7% (89/92) | 0 | 52.3% | 97.4% (224/230) | 0 | 98.6% | 5.3 | 5.3 |
| cta | weighted_drift | 53.4% | 93.2% (219/235) | 0 | 81.8% | 95.3% (343/360) | 0 | 96.1% | 2.9 | 4.2 |
| nyc_bikes | none | 0.0% | - (0/0) | 0 | 0.0% | - (0/0) | 0 | 99.1% | 34.0 | 35.1 |
| nyc_bikes | equal | 0.0% | - (0/0) | 0 | 10.0% | 80.5% (33/41) | 0 | 95.5% | 9.4 | 12.4 |
| nyc_bikes | weighted | 4.8% | 71.4% (15/21) | 0 | 32.5% | 87.4% (118/135) | 0 | 95.0% | 7.2 | 7.8 |
| nyc_bikes | equal_drift | 0.0% | - (0/0) | 0 | 5.2% | 77.3% (17/22) | 0 | 97.6% | 10.4 | 13.9 |
| nyc_bikes | weighted_drift | 3.2% | 50.0% (7/14) | 0 | 25.5% | 83.7% (87/104) | 0 | 94.3% | 7.5 | 8.5 |
| bdg2 | none | 0.6% | 0.0% (0/1) | 0 | 35.6% | 91.1% (51/56) | 0 | 96.9% | 6.0 | 6.0 |
| bdg2 | equal | 6.7% | 75.0% (9/12) | 0 | 48.3% | 95.2% (80/84) | 0 | 96.9% | 5.7 | 5.8 |
| bdg2 | weighted | 10.6% | 93.8% (15/16) | 0 | 51.7% | 96.6% (85/88) | 0 | 98.1% | 5.5 | 4.6 |
| bdg2 | equal_drift | 2.8% | 80.0% (4/5) | 0 | 41.7% | 94.4% (68/72) | 0 | 96.9% | 6.2 | 6.6 |
| bdg2 | weighted_drift | 9.4% | 86.7% (13/15) | 0 | 48.3% | 96.3% (78/81) | 0 | 98.1% | 5.7 | 4.9 |
| pooled | none | 0.1% | 0.0% (0/1) | 0 | 6.1% | 89.5% (51/57) | 0 | 94.2% | 17.4 | 24.1 |
| pooled | equal | 15.8% | 93.4% (156/167) | 0 | 39.5% | 94.9% (392/413) | 0 | 96.8% | 7.0 | 8.5 |
| pooled | weighted | 27.9% | 94.5% (277/293) | 0 | 58.4% | 94.7% (574/606) | 0 | 96.5% | 4.8 | 5.7 |
| pooled | equal_drift | 9.2% | 95.9% (93/97) | 0 | 30.9% | 95.4% (309/324) | 0 | 97.9% | 8.0 | 9.9 |
| pooled | weighted_drift | 25.1% | 90.5% (239/264) | 0 | 52.7% | 93.2% (508/545) | 0 | 95.7% | 5.4 | 6.4 |

Weighted at 10%:
- cta: 22 start dates; answerable 58.2% (52-64%), covered 96.5% (94-99%): pass. Averaging cut s to 0.38 of one place's; 0.35 if the noise were unrelated.
- nyc_bikes: 22 start dates; answerable 4.8% (3-6%), covered 71.4% (50-90%): fail. Averaging cut s to 0.44 of one place's; 0.35 if the noise were unrelated.
- bdg2: 9 start dates; answerable 10.6% (6-17%), covered 93.8% (86-100%): fail. Averaging cut s to 0.40 of one place's; 0.35 if the noise were unrelated.
