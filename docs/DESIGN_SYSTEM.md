# Design system

Fitify uses an Apple-inspired **liquid glass** look: soft frosted cards in light
mode, clean black cards in dark mode, one blue accent, generous radii and
large confident numbers. Light is the default theme; dark is an optional toggle
in Settings. Onboarding is always light.

All tokens live in `lib/core/theme/`. Use them instead of literals.

## Brand mark

The logo is a dumbbell whose bar is an italic "F": navy plates, and an F with a
cyan-to-blue-to-indigo gradient. It is drawn as vector geometry, never a bitmap:

- `FitifyLogo` (`lib/core/widgets/fitify_logo.dart`) paints the mark at any
  size. Its plates follow the theme (navy on light, near-white on dark).
- `FitifyAppIcon` is the home-screen icon as a widget (the mark on a light
  rounded tile). It is used on the splash, the login screen and the welcome
  screen.
- The SVG masters and the icon exports live in [`branding/`](../branding/README.md).
  Brand colours are `AppColors.brandF`, `brandPlatesLight`, `brandPlatesDark`
  and `brandTile`.

## Colour

Main-app colours are **getters** in `AppColors` that return the light or dark
value depending on the current mode. Flip the mode with `AppColors.setMode(dark)`
(done by `ThemeController`), and every widget reading `AppColors.x` reskins on
its next rebuild.

| Token | Light | Dark | Use |
|---|---|---|---|
| `background` | `#F4F5FA` | `#0A0B0E` | Screen background |
| `surface` | `#FFFFFF` | `#15171C` | Cards |
| `surfaceElevated` | `#E9EDF6` | `#1C1F26` | Raised elements |
| `surfaceHighlight` | `#DCE2EF` | `#262A33` | Pressed / selected |
| `accent` | `#2563FF` | `#3B82FF` | Primary actions, highlights |
| `accentSoft` | `#DCE6FF` | `#1B2A4A` | Tinted backgrounds |
| `textPrimary` | `#10131C` | `#F3F5FA` | Main text |
| `textSecondary` | `#4C5266` | `#B2B9C8` | Supporting text |
| `textTertiary` | `#6E7686` | `#838B9B` | Captions, hints |
| `success` | `#149963` | `#1FB271` | Good scores, done states |
| `warning` | `#DD7014` | `#F5872A` | Scores under 60, cautions |
| `danger` | `#D93036` | `#E5484D` | Errors, destructive actions |
| `border` | `#D9DEEA` | `#272B34` | Hairlines |

Constants that read on both modes: `accentMuted` (translucent blue),
`premium` (`#F5C518`, the "Go Premium" yellow), `accentGradient`
(`#3B82FF` to `#2563FF`), `ctaDark` (the black pill used on onboarding CTAs).

**Onboarding colours** are plain `const` values prefixed `onb`
(`onbBackground #F3F4F9`, `onbPrimary #2563FF`, `onbGreen`, `onbOrange`,
`onbTip`, `onbBorder`, `onbTrack`, ...). They never change with the theme.

Light-mode secondary and tertiary text are deliberately dark enough to hold
roughly 4.5:1 contrast on white, because they carry 11-13 px labels on glass.

### The `const` rule

Because main-app colours are getters, this does **not** compile:

```dart
const Text('Hi', style: TextStyle(color: AppColors.textPrimary)); // error
```

Drop the `const`:

```dart
Text('Hi', style: TextStyle(color: AppColors.textPrimary));
```

### Score colours

One rule everywhere a form score or ROM value is coloured:

- **60 and above: `success` (green)**
- **Below 60: `warning` (orange)**; ROM bars use an orange-to-green ramp below 60

Implemented once, in `scoreColor()` in `lib/core/theme/score_colors.dart` (used by
the Analyze tab, Discover and the report screen), plus
`RepBarChart._thresholdColor` for ROM bars. Don't write a second threshold. Tested in `test/score_color_test.dart`.

## Typography

Fonts are loaded with `google_fonts`. Use the `AppTextStyles` getters.

| Style | Font | Size / weight | Use |
|---|---|---|---|
| `display` | Space Grotesk | 32 / 700, tracking -0.8 | Tab titles, big headers |
| `headingLarge` | Space Grotesk | 26 / 700 | Screen headers |
| `heading` | Space Grotesk | 22 / 600 | Section headers |
| `title` | Space Grotesk | 18 / 600 | Card titles |
| `bodyLarge` | Inter | 16 / 500 | Emphasised body |
| `body` | Inter | 15 / 400 | Body text |
| `label` | Inter | 14 / 600 | Buttons in lists, labels |
| `caption` | Inter | 13 / 500 | Small supporting text |
| `button` | Space Grotesk | 16 / 600 | Buttons |
| `statValue` | Bebas Neue | 30 / 400 | Big numbers (scores, streaks, stats) |

## Shape and spacing

From `app_theme.dart`:

| `AppRadius` | Value | | `AppSpacing` | Value |
|---|---|---|---|---|
| `card` | 20 | | `xs` | 4 |
| `button` | 16 | | `sm` | 8 |
| `chip` | 14 | | `md` | 16 |
| `sheet` | 28 | | `lg` | 24 |
| | | | `xl` | 32 |
| | | | `screenH` | 24 (horizontal screen padding) |

## Glass surfaces (`lib/core/widgets/glass.dart`)

There are three building blocks. Picking the right one matters for both looks
and performance.

### `AmbientBackground`

Goes behind every screen.

- **Light:** soft drifting colour blobs. This is the "liquid" that the glass
  refracts.
- **Dark:** pure near-black, no blobs. Cards read as clean black instead of
  muddy grey, and it is cheaper to paint.

### `GlassSurface` (everyday cards)

Use for lists, rows, tiles and most cards (`DarkCard`, `WorkoutCard` and the
report tiles are built on it). Parameters: `radius` (24), `padding` (18),
`tint`, `opacity`, `blur` (22), `border`, `shadow`.

- **Light:** real frosted glass, a backdrop blur plus translucent white.
- **Dark:** a solid near-black card (`#181A20` to `#101217`) with a hairline
  border and a faint top sheen, and **no backdrop blur**. Blurring a pure-black
  background only turned cards grey and cost GPU. This was the "black, not
  grey" fix.

### `LiquidPanel` (hero surfaces only)

A real shader-based liquid glass panel (`liquid_glass_renderer`) with lensing
and refraction. Used only for:

- the This-Week card on Discover
- the tab dock
- the chat composer
- the Analyze upload box

Rules:

- **Never inside a scrolling list or row.**
- **Always give it bounded constraints.** Unbounded, it throws
  `Infinity or NaN toInt` from `_RenderGlassGlowLayer`. The framework catches
  it, but it is a bug to avoid.
- It needs Impeller (default on iOS) and an `AmbientBackground` behind it.

## Theming mechanics

- `ThemeController` (`features/app/providers/theme_provider.dart`) holds and
  persists the mode, calls `AppColors.setMode`, and drives `AppTheme.current`.
- In `main()`, the saved mode is applied **before** `runApp`, so there is never
  a flash of the wrong theme. Light is the default when nothing is saved.
- `MaterialApp.theme` is `AppTheme.current`, rebuilt by a `Consumer<ThemeController>`.

## Motion and interaction

- Tab switching is a swipeable `PageView`; the dock pill tracks the drag offset,
  with haptic feedback on settle.
- Page transitions live in `core/navigation/page_transitions.dart`.
- The workout session uses a rest countdown between exercises.

## Voice and copy

- Microcopy (greetings, between-exercise lines, completion messages, tips) is
  **hand-written** in `lib/data/services/coach_copy.dart`, picked from curated
  pools with a rotating seed. It is deliberately not LLM-generated so it never
  reads like filler.
- Greeting sub-lines state facts (today's session focus, or rest), not
  motivational quotes.
- **No em dashes** in UI copy, in the coach's system prompt, or in docs. Use a
  comma, a colon, a period or a plain hyphen.
- The coach replies in 2 to 4 short sentences and uses `- ` bullets for lists.
- Empty states are honest: "No analyses yet", never a fake number.

## Do and don't

| Do | Don't |
|---|---|
| `AppColors.accent`, `AppTextStyles.title`, `AppSpacing.md` | Hex literals and magic numbers in widgets |
| `GlassSurface` for cards | `LiquidPanel` in a `ListView` |
| Test new widgets in both light and dark | Assume light-only |
| Keep onboarding on `onb*` colours | Let onboarding follow the dark toggle |
| Show an empty state when there is no data | Show a placeholder value that looks real |
