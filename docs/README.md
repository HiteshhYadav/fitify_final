# Fitify documentation

Everything you need to understand, run and extend Fitify.

## Suggested reading order

**New to the project (30 minutes):**

1. [`../README.md`](../README.md) - what Fitify is
2. [ARCHITECTURE.md](ARCHITECTURE.md) - the three tiers and how data moves
3. [SETUP.md](SETUP.md) - get it running on your machine
4. [FRONTEND.md](FRONTEND.md) - where things live in the Flutter app

**Working on a specific area:**

| If you are touching... | Read |
|---|---|
| Screens, widgets, navigation, providers | [FRONTEND.md](FRONTEND.md), [DESIGN_SYSTEM.md](DESIGN_SYSTEM.md) |
| Colours, fonts, glass effects, dark mode | [DESIGN_SYSTEM.md](DESIGN_SYSTEM.md) |
| Sign-in, Firestore, saved data, security rules | [BACKEND.md](BACKEND.md) |
| The analysis server or its JSON | [BACKEND.md](BACKEND.md), [ML_PIPELINE.md](ML_PIPELINE.md) |
| The classifier, dataset, training, form scores | [ML_PIPELINE.md](ML_PIPELINE.md) |
| Plan generation, the 28-day timeline, streaks | [PLAN_ENGINE.md](PLAN_ENGINE.md) |
| Tests, conventions, adding features | [DEVELOPMENT.md](DEVELOPMENT.md) |
| The EMG hardware module | [EMG_HARDWARE.md](EMG_HARDWARE.md), [../hardware/BUILD_GUIDE.md](../hardware/BUILD_GUIDE.md) |
| Putting the server and app online | [DEPLOYMENT.md](DEPLOYMENT.md) |

**Understanding the "why":**

- [DECISIONS.md](DECISIONS.md) - key design choices and the bugs that shaped them
- [PROJECT_HISTORY.md](PROJECT_HISTORY.md) - what was built, in what order
- [ROADMAP.md](ROADMAP.md) - known limitations and what comes next

## Academic deliverables in this folder

| File | What it is |
|---|---|
| `Fitify_SRS.pdf` / `.html` | Software Requirements Specification and project report (IEEE-830 style) |
| `Fitify_Technical_Report.pdf` / `.html` | Technical deep-dive for the presentation: dataset, model, pipeline, architecture |
| `Fitify_Promo_Film.html` | 40-second animated promo of the four features. Open in a browser, press Full screen and screen-record it |
| `4.1a_architecture.puml` -> `Fitify_Architecture.png` | 4.1 System architecture |
| `4.1b_techstack.puml` -> `Fitify_TechStack.png` | 4.1 Technology stack |
| `4.2a_usecase.puml` -> `Fitify_UseCase.png` | 4.2 Use case diagram |
| `4.2b_sequence_analysis.puml` -> `Fitify_Sequence_Analysis.png` | 4.2 Sequence diagram for video analysis |
| `4.2c_dfd_level1.puml` -> `Fitify_DFD_L1.png` | 4.2 Data flow diagram, level 1 |
| `4.2d_class_diagram.puml` -> `Fitify_ClassDiagram.png` | 4.2 Class diagram |
| `4.3a_navigation_flow.puml` -> `Fitify_NavFlow.png` | 4.3 UI navigation flowchart |

To re-render a diagram after editing its `.puml` source:

```bash
java -jar plantuml.jar -tpng docs/4.2a_usecase.puml
```

To re-render a PDF from its HTML (macOS, headless Chrome):

```bash
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless \
  --no-pdf-header-footer --print-to-pdf=docs/Fitify_SRS.pdf \
  "file://$PWD/docs/Fitify_SRS.html"
```

There is also [`../README_ML.md`](../README_ML.md), the original ML pipeline
notes. [ML_PIPELINE.md](ML_PIPELINE.md) supersedes it but agrees with it.
