# Local patches to xterm 4.0.0

Vendored from pub.dev (MIT, see LICENSE) and used through
`dependency_overrides` in the app's `pubspec.yaml`.

- `lib/src/ui/painter.dart`: `TerminalPainter.minimumContrastRatio` +
  `ensureContrast`, the equivalent of xterm.js `minimumContrastRatio`.
  Agent CLIs (OpenCode, …) paint their own backgrounds and leave some text in
  the default foreground, which became unreadable (dark on black in light
  mode, light on white in dark mode).
