# Plan engine, progress and recommendations

How Fitify turns onboarding answers into a training program, tracks progress
through it, and picks recommended workouts. None of this uses machine learning
or the network: it is deterministic rule-based code, so **the same profile
always produces the same plan**, and it works offline.

| Piece | File |
|---|---|
| Weekly plan generator | `lib/data/services/plan_engine.dart` |
| 28-day program, completion, streaks, history | `lib/features/app/providers/plan_provider.dart` |
| Exercise pool (~88 exercises) | `lib/data/exercise_catalog.dart` |
| Recommendations for Discover | `lib/data/services/workout_recommender.dart` |

## Inputs

From `UserProfile`: `intensity`, `lastWorkout` (recency), `goals`,
`desiredBodyShape`, `activities`, plus the program **week index**.

## Step 1: sessions per week

| Intensity | Base sessions |
|---|---|
| Easy Start | 3 |
| Break a Little Sweat | 4 |
| Challenging | 5 |
| Push My Limits | 6 |

Then clamped for safety by how recently the user trained:

| Last workout | Clamp |
|---|---|
| Never / more than 6 months ago | 3 to 4 |
| 3 to 6 months ago | 3 to 5 |
| Within a month / this week | no extra clamp (3 to 6) |

So a beginner who picks "Push My Limits" still starts at 4 sessions a week.

## Step 2: split and weekdays

| Sessions | Split | Weekdays (1 = Mon) |
|---|---|---|
| 3 | Full Body x3 | Mon, Wed, Fri |
| 4 | Upper, Lower, Upper, Lower | Mon, Tue, Thu, Fri |
| 5 | Push, Pull, Legs, Full Body, Core & Cardio | Mon, Tue, Wed, Fri, Sat |
| 6 | Push, Pull, Legs, Push, Pull, Legs | Mon to Sat |

Each focus maps to muscle regions (for example Push = chest, shoulders, arms;
Legs = legs, glutes).

## Step 3: difficulty

| Condition | Difficulty |
|---|---|
| Detrained (never / 6+ months) or week 0-1 | Beginner |
| Week 2-3 | Intermediate |
| Week 4+ and intensity Challenging or Push My Limits | Advanced |
| Week 4+ otherwise | Intermediate |

## Step 4: build each session

Goal flags:

- `wantsFatLoss` = goal includes Lose Weight or Improve Fitness
- `wantsMuscle` = goal includes Build Muscle, or desired shape is Muscular or Athletic
- `wantsDumbbell` = activities include Home Fitness and week is 2 or later

Session structure, always in this order:

1. **Warm-up**: one cardio move, chosen by affinity to the user's preferred activities.
2. **Main block**: `3 + min(week / 2, 4)` exercises for the session's regions,
   plus 1 if `wantsMuscle`. Rotated by week and session index for variety.
3. **Finishers**: only if `wantsFatLoss`, `1 + week / 3` HIIT moves.
4. **Cool-down**: one stretch or mobility move.

Duplicates are removed, then volume is tuned:

- Progression is **+8% per week**.
- Timed moves: duration x progression, clamped to 15-120 s.
- Rep moves: base reps x (0.9 if muscle goal, else 1.1) x progression, clamped
  to 6-35 reps (muscle goals stay near 8-12; endurance goals go higher).

Rest between exercises: **20 s** for fat loss, **60 s** for muscle, **40 s**
otherwise.

Preferred activities map to modalities (Home Fitness to dumbbell, Calisthenics,
Stretching, Running to cardio, Yoga, HIIT, Mobility), and exercises matching
those modalities are ranked higher.

## Step 5: the 28-day program

`PlanProvider._buildProgram` builds the Home timeline:

- **28 days, 4 stages of 7 days.**
- Day `d` uses the engine's plan for week `(d - 1) / 7` (weeks 0 to 3) and
  session number `(d - 1) mod sessionsPerWeek`. The weekly split is cycled
  across every day of the timeline, and volume ramps each week.
- Because the program only spans engine weeks 0 to 3, its difficulty goes from
  Beginner to Intermediate. Advanced is reachable only after week 4.
- The program is cached and rebuilt only when the profile or progress changes,
  never on a widget rebuild.

Program title, from the first goal: "28-Day Fat Burn", "28-Day Muscle Gain",
"28-Day Total Fitness", otherwise "28-Day Body Recomp".

Stage names, from the first goal:

| Goal | Stages 1 to 4 |
|---|---|
| Build Muscle | Muscle Awakening, Build the Base, Widen Your Frame, Bulk & Power Up |
| Lose Weight | Ignite, Burn Steady, Shred Mode, Define & Tone |
| Anything else | Foundation, Build Momentum, Level Up, Peak Form |

## Progress tracking

### State

Persisted as `planProgress` (locally and in Firestore):

| Field | Meaning |
|---|---|
| `startDate` | When this plan began |
| `completedIds` | Plan session ids that were finished |
| `completedDates` | Calendar days (`YYYY-MM-DD`) with at least one workout |
| `completedDays` | Program day numbers (1-28) that were finished |

The plan itself is never stored; it is regenerated from the profile.

### Day status

- `currentDay` = days since `startDate` + 1, clamped to 1-28.
- A day is **done** if its number is in `completedDays`, or it is before
  `currentDay` (the calendar has moved past it).
- `activeDayNumber` = the first day from `currentDay` onward that is not done.
- So finishing the active day **immediately** activates the next one, even if
  the user does two workouts on the same date.

### Completing a session

There is exactly one path, `_recordCompletion`:

1. Capture `activeDayNumber` **before** changing anything.
2. Add today's date; if the workout belongs to the plan, add its session id and
   the captured day number.
3. If nothing changed (already recorded), stop.
4. Rebuild the program so Home flips the day to done and the next to active.
5. Prepend an exercise-level history entry.
6. Persist progress and history together in one Firestore batch.

Library workouts that are not part of the plan still count toward the streak
(their date is recorded) but do not tick a program day.

`test/plan_completion_test.dart` covers: completing today advances the active
day, a second workout on the same date still advances, and completion survives
a provider reload.

### Streak and weekly stats

| Getter | Definition |
|---|---|
| `currentStreak` | Consecutive calendar days with a workout, ending today (or yesterday if today is not done yet). 0 with no history. |
| `completedDaysThisWeek` | Distinct days with a workout in the current Mon-Sun week |
| `completedThisWeek` / `sessionsThisWeek` | Plan sessions done this week vs planned |
| `weekProgress` | The ratio of the two |
| `caloriesThisWeek`, `activeMinutesThisWeek` | Sums of estimates from completed sessions (estimates, not sensor data) |

## Recommendations (Discover tab)

`recommendedWorkouts(library, profile, count: 3)` ranks the shared workout
library:

1. **Goal weights** add points to workout categories (for example Lose Weight:
   weight loss +3, cardio +2, full body +1; Build Muscle: muscle gain +3,
   strength +2).
2. **Activity weights** add points the same way (Running: cardio +2; Yoga:
   mobility +2, stretching +1; ...).
3. **Modality match**: up to +2 for the share of a workout's exercises that
   match preferred activities.
4. **Difficulty match** against a target level from recency and intensity:
   +2 exact, +0.75 one step off, -1.5 further; an extra -1 for advanced
   workouts when the user is a beginner.
5. A tiny deterministic tiebreak from the workout id, so results are stable,
   not random.

**Gender is deliberately not used.** Steering "men to strength, women to
cardio" would be a stereotype; everyone is scored on the same catalog the same
way.
