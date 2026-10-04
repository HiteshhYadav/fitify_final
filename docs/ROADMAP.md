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
| Server must be running | Analysis needs the local Flask server; it has no authentication and is not hosted. |
| Overlay depends on the server | Saved reports point at the server's overlay URL. If that machine or address changes, older overlays stop playing (scores and charts remain). |

### App

| Limitation | Detail |
|---|---|
| Android analysis not configured | `kAnalysisServer` is `127.0.0.1` (correct for the iOS simulator). Android needs `10.0.2.2` (emulator) or a LAN IP, plus a cleartext-HTTP allowance in the manifest. |
| Client-side Groq key | Fine for a demo, not for production. |
| Self-reported completion | Streaks and progress trust that the user did the workout. |
| Estimates, not measurements | Calories and minutes come from tables, not sensors. |
| One chat thread | The coach keeps a single conversation (`main`). |
| History loading | The latest 50 workout and analysis records are loaded. |
| Widget test skipped | `test/widget_test.dart` needs Firebase mocks to run. |

### EMG

Not implemented. Hardware chosen; see [EMG_HARDWARE.md](EMG_HARDWARE.md).

## Next steps

### Near term

1. **EMG phase 1-4:** bench signal, verified sample rate, firmware envelope,
   Wi-Fi streaming to the server.
2. **Android analysis support:** platform-aware `kAnalysisServer`, cleartext
   allowance (or HTTPS), and the INTERNET permission for release builds.
3. **Re-enable the widget test** with Firebase test mocks.

### Medium term

4. **EMG phase 5-8:** MVC calibration, video sync by cross-correlation, second
   channel for left/right balance, real values in `emg_screen.dart`.
5. **Analysis in the chat:** attach the latest report (later, EMG) so the coach
   can comment on it.
6. **Model rigor:** group the split by source video, add an "unknown / other"
   class or an out-of-distribution threshold, record the 1-D CNN baseline
   accuracy.

### Longer term

7. **Hosted analysis service** with authentication, so the app works without a
   laptop nearby.
8. **On-device inference** (TFLite) for the classifier, and possibly pose.
9. **Server-side proxy for the LLM key.**
10. Live, real-time feedback during a set.

## Cleanup candidates (small, safe)

- `MockAnalysisRepository` is still created in `main.dart` and injected into
  `AnalysisProvider`, but nothing uses it since the mock fallback was removed.
- The class doc comment on `AnalysisProvider` still mentions an offline mock
  fallback; the method docs (correctly) say it returns `null` instead.
- The header comment in `plan_engine.dart` describes stages over weeks 0-7,
  while the app's program covers 28 days (engine weeks 0-3). See
  [PLAN_ENGINE.md](PLAN_ENGINE.md).
- The analysis server still returns `issues` and `recommendations`, which the
  report screen no longer shows. Either display them elsewhere or drop them.
