# Branding

The Fitify mark: a dumbbell whose bar is an italic "F". Everything is drawn as
vector geometry in a 200 x 80 box, so it stays sharp at any size.

| File | Use |
|---|---|
| `fitify_mark.svg` | The master mark (navy plates, for light backgrounds) |
| `fitify_mark_dark.svg` | Same mark with light plates, for dark backgrounds |
| `fitify_icon.svg` | Full-bleed app icon (iOS, the OS rounds the corners) |
| `fitify_icon_rounded.svg` | Rounded tile with a transparent margin (macOS, web, Android legacy, Windows) |
| `fitify_icon_android_foreground.svg` | Android adaptive icon foreground (inside the 66% safe zone) |
| `fitify_mark.png`, `fitify_icon_1024.png` | Ready-made exports for slides and documents |

Colours: F gradient `#38BDF8` to `#2563FF` to `#4338CA` (top right to bottom
left); plates `#334155` to `#0F172A` (light) or `#F1F5F9` to `#CBD5E1` (dark).
Icon background `#FFFFFF` to `#EAEFF8`.

In the app the mark is drawn by `FitifyLogo` and the icon tile by
`FitifyAppIcon` (`lib/core/widgets/fitify_logo.dart`), using the same
coordinates. If you change the SVG, change the painter too.

To re-export the platform icons, render the SVGs at 1024 px (for example with
headless Chrome or any SVG renderer) and resize into
`ios/Runner/Assets.xcassets/AppIcon.appiconset`, `macos/.../AppIcon.appiconset`,
`android/app/src/main/res/mipmap-*` (`ic_launcher`, `ic_launcher_foreground`,
`launch_image`), `web/icons`, `web/favicon.png` and
`windows/runner/resources/app_icon.ico`.
