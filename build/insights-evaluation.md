# Insights evaluation

Written by `InsightEvaluationTests.testFullEvaluationReport`; do not edit by hand.

Every built-in Scenario Lab scenario, 100 seeds each (scenario seed + 1000·i), last 90 days, last wake day 2026-06-30 unless the scenario sets one, UTC unless it sets a zone.

## Rules

- A night belongs to the day 12 hours before it began; food, drink and activity since the previous night (at most 24 hours) belong to that day. Missing data is missing, never zero.
- With/without: caffeine after 3 pm, alcohol, a bedtime more than an hour later than the median. High/low by the period median: caffeine total, last meal time and size, active minutes, sunlight, stress.
- Shown only with at least 14 usable days, 5 in each group, a difference of at least 30 minutes or 0.5 points, and a permutation test (4999 shuffles) at 0.05 divided by the number of comparisons (Bonferroni). At most five.
- Factors with |phi| of 0.7 or more are named together.
- A planted effect counts as found when a finding with that outcome and direction names the factor. Every other finding counts as false, including a planted factor on an outcome it was not planted on.

## Planted effects

| Scenario | Planted effect | Found | 80% target |
|---|---|---|---|
| active-days | activeDay → sleepMinutes | 18/100 | **MISSED** |
| active-days | activeDay → sleepQuality | 56/100 | **MISSED** |
| confounded | lateBedtime → sleepQuality | 100/100 | met |
| evening-alcohol | eveningAlcohol → sleepQuality | 100/100 | met |
| late-caffeine | lateCaffeine → sleepMinutes | 98/100 | met |
| late-caffeine-mild | lateCaffeine → sleepMinutes | 3/100 | none |
| low-sunlight | lowSunlight → sleepMinutes | 69/100 | **MISSED** |
| new-user | lateCaffeine → sleepMinutes | 0/100 | none |
| sparse-logger | lateCaffeine → sleepMinutes | 17/100 | none |
| stressful-weeks | highStress → sleepMinutes | 82/100 | met |
| stressful-weeks | highStress → sleepQuality | 99/100 | met |
| two-causes | lateCaffeine → sleepMinutes | 97/100 | met |
| two-causes | highStress → sleepMinutes | 89/100 | met |

The targets cover the `findEffects` scenarios and `confounded`. Nothing was tuned to meet them.
`active-days` and `low-sunlight` plant a yes/no effect (30 minutes or more of activity, under 30 minutes of daylight). The app splits at the person's median instead, which mixes days with and without the effect in one group and brings the difference close to the smallest one shown.

## Nothing going on

Seeds with any finding: 1/100 (target at most 5%): met.

## False findings

| Scenario | Seeds with a false finding | False findings (factor → outcome: seeds) |
|---|---|---|
| active-days | 1/100 | lastMealSize → stress (lower): 76104 |
| confounded | 0/100 | none |
| evening-alcohol | 0/100 | none |
| late-caffeine | 1/100 | lastMealTime → stress (higher): 75101 |
| late-caffeine-mild | 3/100 | activeMinutes → sleepMinutes (higher): 44102; lateCaffeine → stress (lower): 90102; sunlight → sleepMinutes (higher): 43102 |
| low-sunlight | 1/100 | lastMealTime → stress (lower): 33106 |
| new-user | 0/100 | none |
| nothing-going-on | 1/100 | lastMealTime → stress (higher): 81109 |
| shift-worker | 0/100 | none |
| sparse-logger | 1/100 | lastMealSize → stress (lower): 29110 |
| stressful-weeks | 4/100 | lastMealSize → sleepQuality (higher): 58105; lastMealTime → stress (higher): 64105; lateCaffeine → stress (higher): 17105; sunlight → sleepQuality (higher): 76105 |
| traveller | 1/100 | activeMinutes → stress (lower): 67113 |
| two-causes | 2/100 | activeMinutes → sleepMinutes (higher): 1107; activeMinutes → stress (higher): 73107 |

## What is logged (base seed)

- `new-user`: Meals logged on 6 of 90 days; Sleep recorded on 6 of 90 days; Activity recorded on 5 of 90 days; Sunlight recorded on 6 of 90 days; Stress recorded on 6 of 90 days.
- `shift-worker`: Meals logged on 90 of 90 days; Sleep recorded on 90 of 90 days; Activity recorded on 68 of 90 days; Sunlight recorded on 90 of 90 days; Stress recorded on 90 of 90 days.
- `sparse-logger`: Meals logged on 36 of 90 days; Sleep recorded on 36 of 90 days; Activity recorded on 25 of 90 days; Sunlight recorded on 36 of 90 days; Stress recorded on 36 of 90 days.
- `traveller`: Meals logged on 90 of 90 days; Sleep recorded on 90 of 90 days; Activity recorded on 66 of 90 days; Sunlight recorded on 90 of 90 days; Stress recorded on 90 of 90 days.

## Known limitations

- Meals store no time zone, so clock times are read in the current one: after travel, “after 3 pm” can be misjudged.
- The permutation test treats days as independent; effects that run over several days (a stressful week) look more certain than they are.

## What the user sees (base seed)

Footer on the screen: “These are things that tend to go together in your own data. They do not show that one causes another, and this is not medical advice.”

### Active days (`active-days`, seed 104)

> **More activity tends to go with better sleep quality**  
> On days with more than 43 active minutes, your sleep quality was 0.9 points higher on average (out of 5) (33 days vs 34).
>

What was different on 2026-06-29:

- Coffee at 4:02 pm; you usually have your last caffeine by 8:07 am.
- 5 active minutes; you usually have 31.
- 190 mg of caffeine; your typical day has 95 mg.

False finding, seed 76104: **A bigger last meal tends to go with less stress the next day** — On days when your last meal was more than 432 kcal, your stress the next day was 0.6 points lower on average (out of 5) (45 days vs 44).

### Confounded (`confounded`, seed 108)

> **Alcohol tends to go with worse sleep quality**  
> On days with alcohol, your sleep quality was 1.0 points lower on average (out of 5) (26 days vs 64). Those days also tended to be days with a late bedtime, so these can't be told apart.
>

What was different on 2026-06-29:

- 17 minutes of sunlight; you usually get 78.
- 190 mg of caffeine; your typical day has 95 mg.
- Last meal of 600 kcal; yours is usually about 382 kcal.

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

False finding, seed 44102: **More activity tends to go with longer sleep** — On days with more than 36 active minutes, you slept 42 minutes more on average (32 days vs 37).

False finding, seed 90102: **Late caffeine tends to go with less stress the next day** — On days with caffeine after 3 pm, your stress the next day was 0.5 points lower on average (out of 5) (41 days vs 48). Those days also tended to be days with more caffeine, so these can't be told apart.

False finding, seed 43102: **More sunlight tends to go with longer sleep** — On days with more than 81 minutes of sunlight, you slept 34 minutes more on average (45 days vs 45).

### Low sunlight (`low-sunlight`, seed 106)

> No clear patterns in the last 90 days.

What was different on 2026-06-29:

- 7 active minutes; you usually have 34.
- Stress 1 out of 5; your typical day is 2.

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

### Shift worker (`shift-worker`, seed 112)

> No clear patterns in the last 90 days.

What was different on 2026-06-29:

- Stress 3 out of 5; your typical day is 2.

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

What was different on 2026-06-29:

- Coffee at 3:57 pm; you usually have your last caffeine by 8:04 am.
- 190 mg of caffeine; your typical day has 95 mg.
- 25 minutes of sunlight; you usually get 56.

False finding, seed 58105: **A bigger last meal tends to go with better sleep quality** — On days when your last meal was more than 463 kcal, your sleep quality was 0.5 points higher on average (out of 5) (45 days vs 45).

False finding, seed 64105: **A later last meal tends to go with more stress the next day** — On days when your last meal was after 6:59 pm, your stress the next day was 0.8 points higher on average (out of 5) (43 days vs 46).

False finding, seed 17105: **Late caffeine tends to go with more stress the next day** — On days with caffeine after 3 pm, your stress the next day was 0.9 points higher on average (out of 5) (39 days vs 50). Those days also tended to be days with more caffeine, so these can't be told apart.

False finding, seed 76105: **More sunlight tends to go with better sleep quality** — On days with more than 70 minutes of sunlight, your sleep quality was 0.6 points higher on average (out of 5) (45 days vs 45).

### Traveller (`traveller`, seed 113)

> No clear patterns in the last 90 days.

What was different on 2026-04-14:

- Coffee at 8:05 am; your last caffeine is usually later, around 10:54 am.
- 94 minutes of sunlight; you usually get 64.
- Stress 1 out of 5; your typical day is 2.

False finding, seed 67113: **More activity tends to go with less stress the next day** — On days with more than 32 active minutes, your stress the next day was 0.6 points lower on average (out of 5) (32 days vs 35).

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

False finding, seed 1107: **More activity tends to go with longer sleep** — On days with more than 42 active minutes, you slept 39 minutes more on average (28 days vs 28).

False finding, seed 73107: **More activity tends to go with more stress the next day** — On days with more than 31 active minutes, your stress the next day was 1.0 points higher on average (out of 5) (33 days vs 35).

