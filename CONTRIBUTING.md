# Contributing

Thanks for looking. HyperSpace is a macOS menu bar app (SwiftPM, no Xcode project, no dependencies). The architecture is in [docs/01-architecture.md](docs/01-architecture.md); where the docs and the code disagree, the code wins, so please fix the docs.

## Constraints

- Targets **macOS 13** and must build and pass its tests with the **Command Line Tools only** (CI checks exactly that).
- No SwiftUI macros (`@State`, `@Observable`, `#Preview`): view state lives in `ObservableObject` models with `@Published`.
- The only permission the app may ask for is **Accessibility**. No Input Monitoring, Screen Recording, notifications, drivers or root.
- Settings models write the user's real config file (`~/.config/hyperspace/config.json` by default): **test pure functions, not the models**.

## Workflow

```bash
make test    # unit tests (Swift Testing)
make run     # quit the running copy, rebuild, open the new one
make app     # build/HyperSpace.app
build/HyperSpace.app/Contents/MacOS/HyperSpace --render-settings <folder>   # PNGs of every settings page
```

1. Work happens on `develop` (CI runs on `develop`, `main` and every pull request); releases are merged into `main`. Open pull requests against `develop`.
2. `make test` must pass. Add a test for new logic, in the file of its subject.
3. Change the docs in the same pull request when behaviour, config keys or actions change (`docs/02-configuration.md`, `docs/05-actions.md`, ...).
4. A UI change: attach the screenshots CI builds (the `settings-screenshots` artifact), or the output of `--render-settings`.
5. Commit messages: a short subject in the form `Area: what changed` (for example `Tiling: parked windows come back on a display`).

## Reporting a bug

Use the bug template and paste **Menu bar -> Copy Debug Info** (window titles are shortened to 40 characters). See [docs/10](docs/10-permissions-troubleshooting-build.md#copy-debug-info).
