# Insights evaluation

Written by `InsightEvaluationTests.testFullEvaluationReport`; do not edit by hand.

Every built-in Scenario Lab scenario, 100 seeds each (scenario seed + 1000·i), last 90 days, last wake day 2026-06-30 unless the scenario sets one, UTC unless it sets a zone.

## Rules

- A night belongs to the day 12 hours before it began; food, drink and activity since the previous night (at most 24 hours) belong to that day. Missing data is missing, never zero, with one exception, for the activity comparison (below).
- With/without: caffeine after 3 pm, alcohol, a bedtime more than an hour later than the median. High/low by the period median: caffeine total, last meal time and size, stress.
- Active minutes and sunlight are split at 30 minutes (high = at least 30), or at the median when either side would have fewer than 5 days.
- There is no way to log a rest day, so a day with no activity counts as 0 active minutes when activity was recorded in the 7 days before it, unless an activity suggestion for the day is waiting for review.
- Shown only with at least 14 usable days, 5 in each group, a difference of at least 30 minutes or 0.5 points, and a permutation test (4999 shuffles) at 0.05 divided by the number of comparisons (Bonferroni). At most five.
- Factors with |phi| of 0.7 or more are named together.
- A planted effect counts as found when a finding with that outcome and direction names the factor. Every other finding counts as false, including a planted factor on an outcome it was not planted on.

## Planted effects

| Scenario | Planted effect | Before | Found | 80% target |
|---|---|---|---|---|
| active-days | activeDay → sleepMinutes | 18/100 | 81/100 | met |
| active-days | activeDay → sleepQuality | 56/100 | 100/100 | met |
| confounded | lateBedtime → sleepQuality | 100/100 | 100/100 | met |
| evening-alcohol | eveningAlcohol → sleepQuality | 100/100 | 100/100 | met |
| late-caffeine | lateCaffeine → sleepMinutes | 98/100 | 98/100 | met |
| late-caffeine-mild | lateCaffeine → sleepMinutes | 3/100 | 3/100 | none |
| low-sunlight | lowSunlight → sleepMinutes | 69/100 | 92/100 | met |
| new-user | lateCaffeine → sleepMinutes | 0/100 | 0/100 | none |
| sparse-logger | lateCaffeine → sleepMinutes | 17/100 | 17/100 | none |
| stressful-weeks | highStress → sleepMinutes | 82/100 | 82/100 | met |
| stressful-weeks | highStress → sleepQuality | 99/100 | 99/100 | met |
| two-causes | lateCaffeine → sleepMinutes | 97/100 | 97/100 | met |
| two-causes | highStress → sleepMinutes | 89/100 | 89/100 | met |

The targets cover the `findEffects` scenarios and `confounded`.
The 30-minute lines equal the generator's own thresholds (30 minutes or more of activity, under 30 minutes of daylight), so the Lab confirms the implementation but cannot validate the thresholds for real people.
Before: activity and sunlight were split at the person's median, which mixed days with and without the planted effect in one group, and days with no activity recorded were left out.

## Nothing going on

Seeds with any finding: 2/100, before 1/100 (target at most 5%): met.

## False findings

| Scenario | Before | Seeds with a false finding | False findings (factor → outcome: seeds) |
|---|---|---|---|
| active-days | 1/100 | 2/100 | lastMealSize → stress (lower): 76104; sunlight → stress (lower): 87104 |
| confounded | 0/100 | 1/100 | sunlight → sleepQuality (higher): 9108 |
| evening-alcohol | 0/100 | 0/100 | none |
| late-caffeine | 1/100 | 1/100 | lastMealTime → stress (higher): 75101 |
| late-caffeine-mild | 3/100 | 3/100 | lateCaffeine → stress (lower): 90102; sunlight → sleepMinutes (higher): 43102; sunlight → sleepQuality (lower): 64102 |
| low-sunlight | 1/100 | 2/100 | activeMinutes → stress (higher): 31106; lastMealTime → stress (lower): 33106 |
| new-user | 0/100 | 0/100 | none |
| nothing-going-on | 1/100 | 2/100 | lastMealTime → stress (higher): 81109; sunlight → stress (lower): 51109 |
| shift-worker | 0/100 | 2/100 | activeMinutes → stress (lower): 39112; sunlight → stress (lower): 27112 |
| sparse-logger | 1/100 | 1/100 | lastMealSize → stress (lower): 29110 |
| stressful-weeks | 4/100 | 7/100 | lastMealSize → sleepQuality (higher): 58105; lastMealTime → stress (higher): 64105; lateCaffeine → stress (higher): 17105; sunlight → sleepMinutes (lower): 105, 85105; sunlight → sleepQuality (lower): 50105, 72105 |
| traveller | 1/100 | 0/100 | none |
| two-causes | 2/100 | 1/100 | activeMinutes → stress (higher): 47107 |

## What is logged (base seed)

- `new-user`: Meals logged on 6 of 90 days; Sleep recorded on 6 of 90 days; Activity recorded on 5 of 90 days; Sunlight recorded on 6 of 90 days; Stress recorded on 6 of 90 days; 1 day with no activity recorded is compared as a day without activity.
- `shift-worker`: Meals logged on 90 of 90 days; Sleep recorded on 90 of 90 days; Activity recorded on 68 of 90 days; Sunlight recorded on 90 of 90 days; Stress recorded on 90 of 90 days; 22 days with no activity recorded are compared as days without activity.
- `sparse-logger`: Meals logged on 36 of 90 days; Sleep recorded on 36 of 90 days; Activity recorded on 25 of 90 days; Sunlight recorded on 36 of 90 days; Stress recorded on 36 of 90 days; 44 days with no activity recorded are compared as days without activity.
- `traveller`: Meals logged on 90 of 90 days; Sleep recorded on 90 of 90 days; Activity recorded on 66 of 90 days; Sunlight recorded on 90 of 90 days; Stress recorded on 90 of 90 days; 24 days with no activity recorded are compared as days without activity.

## Known limitations

- Meals store no time zone, so clock times are read in the current one: after travel, “after 3 pm” can be misjudged.
- The permutation test treats days as independent; effects that run over several days (a stressful week) look more certain than they are.

## What the user sees (base seed)

Footer on the screen: “These are things that tend to go together in your own data. They do not show that one causes another, and this is not medical advice.”

### Active days (`active-days`, seed 104)

> **More activity tends to go with better sleep quality**  
> On days with at least 30 active minutes, your sleep quality was 1.0 points higher on average (out of 5) (44 days vs 45).
>
> **More activity tends to go with longer sleep**  
> On days with at least 30 active minutes, you slept 31 minutes more on average (44 days vs 45).
>

What was different on 2026-06-29:

- Coffee at 4:02 pm; you usually have your last caffeine by 8:07 am.
- 5 active minutes; you usually have 31.
- 190 mg of caffeine; your typical day has 95 mg.

False finding, seed 76104: **A bigger last meal tends to go with less stress the next day** — On days when your last meal was more than 432 kcal, your stress the next day was 0.6 points lower on average (out of 5) (45 days vs 44).

False finding, seed 87104: **More sunlight tends to go with less stress the next day** — On days with at least 30 minutes of sunlight, your stress the next day was 0.6 points lower on average (out of 5) (72 days vs 17).

### Confounded (`confounded`, seed 108)

> **Alcohol tends to go with worse sleep quality**  
> On days with alcohol, your sleep quality was 1.0 points lower on average (out of 5) (26 days vs 64). Those days also tended to be days with a late bedtime, so these can't be told apart.
>

What was different on 2026-06-29:

- 17 minutes of sunlight; you usually get 78.
- 190 mg of caffeine; your typical day has 95 mg.
- Last meal of 600 kcal; yours is usually about 382 kcal.

False finding, seed 9108: **More sunlight tends to go with better sleep quality** — On days with at least 30 minutes of sunlight, your sleep quality was 0.7 points higher on average (out of 5) (70 days vs 20).

### Evening alcohol (`evening-alcohol`, seed 103)

> **Alcohol tends to go with worse sleep quality**  
> On days with alcohol, your sleep quality was 0.8 points lower on average (out of 5) (29 days vs 61).
>

What was different on 2026-06-28:

- Coffee at 4:03 pm; you usually have your last caffeine by 8:08 am.
- 10 minutes of sunlight; you usually get 81.
- 190 mg of caffeine; your typical day has 95 mg.

### Late caffeine (`late-caffeine`, seed 101)

> **Late caffeine tends to go with shorter sleep**  
> On days with caffeine after 3 pm, you slept 47 minutes less on average (42 days vs 48). Those days also tended to be days with more caffeine, so these can't be told apart.
>

What was different on 2026-06-29:

- 55 active minutes; you usually have 33.
- 121 minutes of sunlight; you usually get 90.

False finding, seed 75101: **A later last meal tends to go with more stress the next day** — On days when your last meal was after 6:59 pm, your stress the next day was 0.6 points higher on average (out of 5) (44 days vs 45).

### Late caffeine, mild (`late-caffeine-mild`, seed 102)

> No clear patterns in the last 90 days.

What was different on 2026-06-29:

- Coffee at 8:10 am; your last caffeine is usually later, around 3:50 pm.
- 133 minutes of sunlight; you usually get 66.
- 65 active minutes; you usually have 31.

False finding, seed 90102: **Late caffeine tends to go with less stress the next day** — On days with caffeine after 3 pm, your stress the next day was 0.5 points lower on average (out of 5) (41 days vs 48). Those days also tended to be days with more caffeine, so these can't be told apart.

False finding, seed 43102: **More sunlight tends to go with longer sleep** — On days with at least 30 minutes of sunlight, you slept 38 minutes more on average (70 days vs 20).

False finding, seed 64102: **More sunlight tends to go with worse sleep quality** — On days with at least 30 minutes of sunlight, your sleep quality was 0.6 points lower on average (out of 5) (78 days vs 12).

### Low sunlight (`low-sunlight`, seed 106)

> No clear patterns in the last 90 days.

What was different on 2026-06-29:

- 7 active minutes; you usually have 34.
- Stress 1 out of 5; your typical day is 2.

False finding, seed 31106: **More activity tends to go with more stress the next day** — On days with at least 30 active minutes, your stress the next day was 0.5 points higher on average (out of 5) (37 days vs 51).

False finding, seed 33106: **A later last meal tends to go with less stress the next day** — On days when your last meal was after 7 pm, your stress the next day was 0.6 points lower on average (out of 5) (41 days vs 48).

### New user (`new-user`, seed 111)

> 8 more nights to go

What was different on 2026-06-29:

- Not enough earlier days yet to know your typical day.

### Nothing going on (`nothing-going-on`, seed 109)

> No clear patterns in the last 90 days.

What was different on 2026-06-29:

- Stress 1 out of 5; your typical day is 3.
- 10 active minutes; you usually have 36.

False finding, seed 81109: **A later last meal tends to go with more stress the next day** — On days when your last meal was after 7:01 pm, your stress the next day was 0.9 points higher on average (out of 5) (43 days vs 46).

False finding, seed 51109: **More sunlight tends to go with less stress the next day** — On days with at least 30 minutes of sunlight, your stress the next day was 1.0 points lower on average (out of 5) (70 days vs 19).

### Shift worker (`shift-worker`, seed 112)

> No clear patterns in the last 90 days.

What was different on 2026-06-29:

- Stress 3 out of 5; your typical day is 2.

False finding, seed 39112: **More activity tends to go with less stress the next day** — On days with at least 30 active minutes, your stress the next day was 0.5 points lower on average (out of 5) (41 days vs 48).

False finding, seed 27112: **More sunlight tends to go with less stress the next day** — On days with at least 30 minutes of sunlight, your stress the next day was 0.7 points lower on average (out of 5) (71 days vs 18).

### Sparse logger (`sparse-logger`, seed 110)

> No clear patterns in the last 90 days.

What was different on 2026-06-29:

- Coffee at 3:59 pm; you usually have your last caffeine by 12:04 pm.
- 18 active minutes; you usually have 46.

False finding, seed 29110: **A bigger last meal tends to go with less stress the next day** — On days when your last meal was more than 414 kcal, your stress the next day was 1.2 points lower on average (out of 5) (10 days vs 5).

### Stressful weeks (`stressful-weeks`, seed 105)

> **Higher stress tends to go with worse sleep quality**  
> On days with stress above 3 (out of 5), your sleep quality was 0.9 points lower on average (out of 5) (28 days vs 62).
>
> **Higher stress tends to go with shorter sleep**  
> On days with stress above 3 (out of 5), you slept 35 minutes less on average (28 days vs 62).
>
> **More sunlight tends to go with shorter sleep**  
> On days with at least 30 minutes of sunlight, you slept 31 minutes less on average (71 days vs 19).
>

What was different on 2026-06-29:

- Coffee at 3:57 pm; you usually have your last caffeine by 8:04 am.
- 190 mg of caffeine; your typical day has 95 mg.
- 25 minutes of sunlight; you usually get 56.

False finding, seed 58105: **A bigger last meal tends to go with better sleep quality** — On days when your last meal was more than 463 kcal, your sleep quality was 0.5 points higher on average (out of 5) (45 days vs 45).

False finding, seed 64105: **A later last meal tends to go with more stress the next day** — On days when your last meal was after 6:59 pm, your stress the next day was 0.8 points higher on average (out of 5) (43 days vs 46).

False finding, seed 17105: **Late caffeine tends to go with more stress the next day** — On days with caffeine after 3 pm, your stress the next day was 0.9 points higher on average (out of 5) (39 days vs 50). Those days also tended to be days with more caffeine, so these can't be told apart.

False finding, seed 105: **More sunlight tends to go with shorter sleep** — On days with at least 30 minutes of sunlight, you slept 31 minutes less on average (71 days vs 19).

False finding, seed 50105: **More sunlight tends to go with worse sleep quality** — On days with at least 30 minutes of sunlight, your sleep quality was 0.7 points lower on average (out of 5) (68 days vs 22).

### Traveller (`traveller`, seed 113)

> No clear patterns in the last 90 days.

What was different on 2026-04-14:

- Coffee at 8:05 am; your last caffeine is usually later, around 10:54 am.
- 94 minutes of sunlight; you usually get 64.
- Stress 1 out of 5; your typical day is 2.

### Two causes (`two-causes`, seed 107)

> **Late caffeine tends to go with shorter sleep**  
> On days with caffeine after 3 pm, you slept 46 minutes less on average (37 days vs 53). Those days also tended to be days with more caffeine, so these can't be told apart.
>
> **Higher stress tends to go with shorter sleep**  
> On days with stress above 3 (out of 5), you slept 46 minutes less on average (28 days vs 62).
>

What was different on 2026-06-29:

- Coffee at 8:10 am; your last caffeine is usually later, around 12 pm.
- 127 minutes of sunlight; you usually get 83.
- Stress 1 out of 5; your typical day is 2.

False finding, seed 47107: **More activity tends to go with more stress the next day** — On days with at least 30 active minutes, your stress the next day was 0.9 points higher on average (out of 5) (30 days vs 58).

