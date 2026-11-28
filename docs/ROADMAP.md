# Roadmap and known limitations

Stated plainly so nobody is surprised, in a demo or in code review.

## Known limitations

### ML and analysis

| Limitation | Detail |
|---|---|
| Fixed 12 exercises | A movement outside the set is mapped to the nearest class (with low confidence). There is no "unknown" class. |
| Small test set | The 15% test split is about 125 clips, so 95.1% has wide error bars. |
| Split is per clip | Not grouped by source video or person; near-duplicates could straddle the split. |
| Not real time | Upload-and-analyse. End-to-end time is dominated by per-frame pose extraction, not the 1 ms classifier. |
| Fast shallow reps | Very fast partial reps can undercount. |
| Needs the server | Analysis, the online coach and muscle monitoring need the server: a laptop one, or the hosted one ([DEPLOYMENT.md](DEPLOYMENT.md)). The hosted server is a single small machine, one clip at a time on 2 vCPU, and a restart cancels any clip in progress. |
| Overlay depends on the server | Saved reports point at the server's overlay URL, and overlay videos are deleted after 30 days. If the machine or address changes, older overlays stop playing (scores and charts remain). |
| Clips with no person or no reps | These now fail with a message (`no_person`, `no_reps`) instead of a score. The person check is minimal (at least 3 frames with a detected pose), so a clip where the person is only briefly visible can still be scored. |

### App

| Limitation | Detail |
|---|---|
| Server address is fixed at build time | The release APK talks to the one address given in `--dart-define=FITIFY_SERVER=...`, and it must be `https://`. Moving the server means a new build. |
| Self-reported completion | Streaks and progress trust that the user did the workout. |
| Estimates, not measurements | Calories and minutes come from tables, not sensors. |
| One chat thread | The coach keeps a single conversation (`main`). |
| History loading | The latest 50 workout and analysis records are loaded. |
| Widget test skipped | `test/widget_test.dart` needs Firebase mocks to run. |

### EMG

Working end to end with one sensor (ESP32 over Wi-Fi to the server, timed
sessions with calibration and a report in the app) for 8 exercises:
hammer curl, pull-up, push-up, shoulder press, lateral raise, squat, RDL and
plank. Limits that remain:

| Limitation | Detail |
|---|---|
| One sensor | No left/right balance, and one muscle site per session |
| 8 exercises | Not yet: deadlift, hip thrust, leg raises and Russian twist |
| Relative numbers | Effort is "% of your own squeeze" for that session, so it is not comparable between people, days or electrode placements |
| No video sync | EMG and the analysis video are separate; they are not aligned in time |
| Live data is in memory | The last 150 s of signal and running sessions are lost if the server restarts. Finished reports are saved to Firestore by the app |
| Not validated against lab equipment | The numbers are consistent and repeatable, but the sensor has not been checked against a clinical EMG system |

See [EMG_HARDWARE.md](EMG_HARDWARE.md) and
[`hardware/BUILD_GUIDE.md`](../hardware/BUILD_GUIDE.md).

## Next steps

### Near term

1. **Re-enable the widget test** with Firebase test mocks.
2. **More EMG exercises** (deadlift, hip thrust, leg raises, Russian twist).

### Medium term

3. **EMG and video together:** sync by cross-correlation (EMG envelope against
   the joint-angle signal) and a second channel for left/right balance.
4. **Analysis in the chat:** attach the latest report (or EMG session) so the
   coach can comment on it.
5. **Model rigor:** group the split by source video, add an "unknown / other"
   class or an out-of-distribution threshold, record the 1-D CNN baseline
   accuracy.

### Longer term

6. **On-device inference** (TFLite) for the classifier, and possibly pose.
7. Live, real-time feedback during a set.

## Cleanup candidates (small, safe)

- The analysis server still returns `issues` and `recommendations`, which the
  report screen no longer shows. Either display them elsewhere or drop them.
