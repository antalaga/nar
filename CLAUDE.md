# Nar: working rules for Claude

Nar is a native macOS app. Work on branch `main` (the only branch). Remote `origin` is the owner's repo.

## Tests: keep them small (token cost)

- **Never run the full test suite** (`swift test` without a filter) after a change. It takes about six minutes and prints a lot.
- Run only the tests that cover the files you changed, with `swift test --filter <TestClass>`.
- If nothing covers the change (icon, README, scripts), a build is enough: `scripts/build-app.sh release`.
- Keep command output short: filter it with `grep` or `tail`.
- Known failures, not caused by our changes: about 67 tests in `NarCoreTests` need LibreOffice or ffmpeg encoders that are not installed. Do not investigate them.
- Run the full suite only if the owner asks for it.

## Other rules

- Use short, simple sentences (Simplified Technical English).
- When the owner must do something, give one step and wait.
- Ask before installing anything, deleting files, or pushing to GitHub. Ask before each commit unless told to commit and push.
- The owner chose to remove the license and third-party notice files. Do not add them back unless the owner asks. (They remain in git history.)
- Updates are off on purpose: do not add an update feed or key to `Resources/Info.plist`.
- The media player is the separate app Narplayer (`../Narplayer`, repo `antalaga/narplayer`). Nar has no player of its own. The wheel's Open action opens files in Narplayer (`Sources/NarApp/Narplayer.swift`) when it is installed. Nar does not include or install Narplayer; Settings › Tools opens its page. Player changes go in the Narplayer repo.
- `build/Nar.app` is the build output. `/Applications/Nar.app` is a copy: copy again after a new build, only when the owner asks.
