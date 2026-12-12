# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Ateliera is a private journal for designing a life from the inside out. It ships as a native SwiftUI app (`apple/`) and a web and desktop app (`apps/`, `packages/`) that share a vault format, not code. Read [CONTRIBUTING.md](CONTRIBUTING.md) before any change: it holds the process, commit style, privacy, code, domain, test, localisation, accessibility and screenshot rules, and this file does not repeat them. [docs/design.md](docs/design.md) is the design record. Its section 2 principles are not negotiable. [docs/privacy.md](docs/privacy.md) says what the apps store and send.

**The repository is public.** Nothing secret or personal goes into an issue, pull request, commit, comment or fixture. Never use Anna's real journal, cycle, birth or location data to test anything.

## Layout

- `apple/`: the native app for iPhone, iPad and (later) Mac. See [apple/README.md](apple/README.md).
  - `project.yml` is the XcodeGen spec. `Ateliera.xcodeproj` is generated and ignored.
  - `Ateliera/` holds the app, one folder per room or concern: `Capture`, `Journal`, `Foyer`, `Rhythm`, `Season`, `Landscape`, `Identity`, `Wisdom`, `Reflection`, `Search`, `DataManagement`, `Settings`, `Onboarding`, `Theme` and others. `VaultStore.swift` and `RootView.swift` are the hubs.
  - `Ateliera/Content/` holds the reserved written content as JSON, loaded by `Shared/ContentLibrary.swift`.
  - `AtelieraWidgets/` is the widget extension. `Ateliera/Intents/` holds the one App Intent.
  - `AtelieraVaultCore/` is the Rust vault core (atomic, path-contained writes), exposed through UniFFI. `build.sh` builds `VaultCore.xcframework` and `Ateliera/Generated/`, both ignored.
  - `AtelieraTests/` and `AtelieraUITests/` hold the XCTest unit and UI tests.
- `packages/`: the TypeScript layers.
  - `domain` and `rhythm` have no workspace dependencies.
  - `content` (Markdown), `index` (disposable SQLite FTS5), and `storage` (vault ports and adapters) depend on `domain` only.
  - `application` holds the services. `ui` holds pure presentational React.
  - ESLint enforces the layering.
- `apps/studio/`: the React 19 PWA and Tauri desktop host. The Rust host is in `src-tauri/`.
- `fixtures/vaults/`: invented vaults for tests.
- `docs/`: the design record, privacy, the privacy policy draft, ADRs, the product PRD and roadmaps (`docs/product/`), reviews (`docs/reviews/`), and plans.
- `development-log.md`: history of completed work up to August 2026. Later work is in merged pull requests and `changelog/` fragments.

## How it fits together

- **Vault.** A folder of Markdown notes with YAML frontmatter (`schema_version: 1`) plus media. App state lives in `.studio/`: settings, config, views, `backups/` (revisions), `trash/`, `cache/`. The files are the truth; everything else can be rebuilt.
- **Storage.**
  - **Apple:** the user picks the vault folder, kept as a bookmark in `UserDefaults`. All writes go through the Rust core. Some settings (birth data, home place, preferences, draft recovery) still live in `UserDefaults`; #40 and #131 move them.
  - **Web:** the vault lives in OPFS, or IndexedDB where OPFS is missing.
  - **Desktop:** the vault is a folder on disk, written by the Rust host.
- **Sync.** None of the app's own. If the user puts the vault in iCloud Drive, Apple syncs it.
- **Rhythm.** Seasons, moon and natal chart are computed on the device (Meeus). The cycle comes from HealthKit (menstrual flow, read only) and stays in memory.
- **AI.** Foundation Models on the device words the micro-season. Its input is never journal, cycle or birth data, and its output is never written into a note. It is on by default until #280, which lets people connect their own model. The rules are in section 5 of `docs/design.md`.
- **Memory.** A person can connect their own Honcho workspace (`Ateliera/Memory/`) and share one entry at a time, after a preview. `HonchoMemory.swift` is the only Apple file allowed to use the network. Notes kept from AI (`Ateliera/AI/`) are never sent.
- **Lock.** None yet (#133).
- **Notifications.** None.
- **Widgets.** Season and moon only. The App Intent says the same.

## Invariants

- Markdown and media are authoritative; indexes and caches are disposable.
- Writes are atomic, path-contained, schema-validated and recoverable.
- Unknown YAML keys survive in order.
- A note is one piece of text. With no `title`, its first non-empty line is the title.
- Core behaviour works offline and without AI.
- Nothing leaves the device except to Apple services the user turned on, or to somewhere the user sends it, including an AI or memory service they connected. `docs/privacy.md` lists each one.
- Personal data uses `.complete` file protection, or `docs/privacy.md` says why not.
- Entry text, cycle and birth data stay out of logs, notifications, widgets, Spotlight and Siri.
- Export and delete cover every kind of data, with a test.
- Health data is never stored.
- No streaks, overdue badges or guilt-inducing counts.
- Shared algorithms are golden-matched between Swift and TypeScript.

## Running checks

Requires Node 22 and pnpm 10 (`pnpm install --frozen-lockfile`), Xcode, `xcodegen`, and the hermetic Rust toolchain in `.toolchains/`.

`.toolchains/` is ignored, so a fresh clone has to create it once, at the repository root:

```bash
cd "$(git rev-parse --show-toplevel)"
export CARGO_HOME="$PWD/.toolchains/cargo" RUSTUP_HOME="$PWD/.toolchains/rustup"
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal --default-toolchain stable
.toolchains/cargo/bin/rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios aarch64-apple-darwin
```

`apple/AtelieraVaultCore/build.sh` and `scripts/run-rust.mjs` pick it up from there. The Tauri desktop build may need more targets; `pnpm tauri:build` says which.

```bash
pnpm lint            # ESLint (with the layering rule) and Stylelint
pnpm typecheck
pnpm test            # Vitest across every package
pnpm build
pnpm test:e2e        # Playwright: builds, previews on :4173, runs tests/e2e
pnpm rust:fmt && pnpm rust:clippy && pnpm tauri:test
node bin/check-privacy.mjs && node bin/check-licence.mjs
swiftlint lint --strict --baseline .swiftlint-baseline.json
xcrun swift-format lint --strict <changed .swift files>
```

One TypeScript test:

```bash
pnpm --filter @studio/rhythm exec vitest run src/rhythm.test.ts -t "cycle" --coverage.enabled=false
```

`@studio/application` and `@studio/content` enforce 100% coverage in Vitest. A run of one of their files fails that gate even when its tests pass, so pass `--coverage.enabled=false` for single files.

Apple app:

```bash
cd apple
./AtelieraVaultCore/build.sh       # once, and after Rust changes
xcodegen generate                  # after adding or removing files
xcodebuild test -project Ateliera.xcodeproj -scheme Ateliera \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO \
  -only-testing:AtelieraTests/RhythmTests          # drop -only-testing for everything
```

Run date-sensitive tests under other zones too: prefix with `TZ=Pacific/Auckland`, `TZ=America/Los_Angeles` or `TZ=UTC`.

## Traps

- **A new worktree has no `.toolchains/` or `node_modules/`.** Both are ignored. Run `pnpm install --frozen-lockfile` in the worktree, and symlink `.toolchains` from the main checkout (`ln -s ../../../.toolchains .toolchains` from `.claude/worktrees/<name>/`). Never commit the symlink. Without it, `build.sh` and the Rust scripts fail.
- **`build.sh` fails in a worktree since uniffi 0.32** (#266). Reached through the `.toolchains` symlink, `uniffi_bindgen`'s templates can't be read. Until #266 lands, copy `apple/AtelieraVaultCore/VaultCore.xcframework` and `apple/Ateliera/Generated/` from a checkout where the build worked, or run a local copy of `build.sh` that sets `CARGO_HOME` from `$(cd "$root/.toolchains" && pwd -P)`.
- **Lint from the main checkout used to read every worktree.** ESLint and Stylelint lint dot-folders, so `pnpm lint` in the main checkout also linted `.claude/worktrees/*`, with other branches' errors. Both configs now ignore `.claude/**`. That pattern is relative to the directory the tool runs from, so inside a worktree its own files are still checked. Never make it an absolute path. A worktree's own path contains `.claude/worktrees/`, and a pattern matched against absolute paths would make lint inside a worktree check nothing. That happened with PHPCS on Undergrowth.
- **The macOS app target doesn't build on `main`** (#126). Use an iOS simulator destination.
- **The accessibility audit sometimes hangs on GitHub's macOS runners** (#232). The job fails with `<screen>: the accessibility audit timed out three times, so this position went unaudited` and `Failed to get system application: Timed out`, or is cancelled at 90 minutes. That isn't a finding. Rerun the failed jobs (`gh run rerun <run-id> --failed`), up to twice, rather than pushing.
- **Audit findings can depend on the date.** The micro-season name and the invitations change with the day, so a finding can appear on one run and not the next (#254).
- **The simulator seeds a demo vault**; a device opens the folder picker (`VaultStore.swift`, `#if targetEnvironment(simulator)`).
- **Another session may share the main checkout.** Do branch work in a worktree under `.claude/worktrees/`, and never reset or switch the main checkout's branch.

## Pull requests

- Every pull request needs an issue with all five template fields, a branch named `<issue>-<slug>`, and a changelog fragment `changelog/<issue>-<slug>.txt` (`pnpm changelog` folds them into `CHANGELOG.md` at release). A pull request with no user-facing change, such as docs or tooling only, gets the `no-changelog` label instead.
- Commits use the repo-local Novaclaw git identity, in WordPress core style. Don't add `Co-Authored-By` or any AI attribution lines.
- The `gh` CLI has two accounts. Use Novaclaw for this repository: `GH_TOKEN=$(gh auth token --user hello-nova-claw) gh …`.
- A pull request merges only when every check is green, CodeRabbit has approved it (unless it changes only Markdown documentation or is a Dependabot update), and Anna has reviewed it if it touches anything CONTRIBUTING.md reserves for her: the design principles, `docs/privacy.md`, the privacy manifests, entitlements, usage strings or the licence files. Nobody pushes to `main` directly. GitHub enforces none of this, because `main` has no branch protection (#263).
- CodeRabbit doesn't review on its own here, and its limit counts every review asked for by the one account that opens pull requests, dropping to about one an hour after a busy week. So ask once per round: push your fixes, wait for CI to go green, run a local `/code-review` of the diff and fix what it finds, then comment `@coderabbitai review`.
  - It often answers "Review rate limited". Wait about an hour and ask again.
  - It doesn't review a closed or merged pull request, or a commit it has already reviewed.
  - When it says "Review paused", comment `@coderabbitai resume`, then `@coderabbitai review`.
- **Never use `gh pr merge --auto`.** With no branch protection it merges at once, before review or CI, which is how #256 merged unreviewed. Once those conditions hold, merge by hand with `gh pr merge <n> --merge --match-head-commit <sha>`. Run `gh pr view <n> --json state` and confirm it is `OPEN` before every push to its branch.
- Merge `main` into a branch only when it is DIRTY (conflicting). Being behind is not a reason: every push dismisses the approval and restarts CI.
- Every push queues every CI job. GitHub Free runs 5 macOS jobs at once. A push touching `apple/` queues one, or four when it changes the app or its UI tests (the accessibility audit runs as three parallel jobs), so keep **no more than one pull request that changes the app or its UI tests** being pushed at a time, or two that touch only other `apple/` files. Web-only pull requests run on Linux and are limited only by the 20-job total. Recompute this when the CI's macOS jobs change.
- When several sessions work in parallel, give each one a lane: an ordered list of issues in one area, one pull request at a time, so they don't edit the same files.
- Never merge a pull request from outside, or one labelled `privacy`, without Anna's go-ahead, even when it's approved and green.
- Dependabot pull requests can merge once green. If a major upgrade fails, close it and open an issue for the upgrade instead (#261).

## Picking up work

- The board is the [Ateliera project](https://github.com/users/hello-nova-claw/projects/3). Status runs Backlog, Ready, In progress, In review and Done. Priority is P0 (1.0 launch), P1 (1.1) or P2 (Later), and the milestones match. Start with Ready P0 issues in the 1.0 launch milestone.
- The pinned issue #263 lists the decisions and checks waiting for Anna. Don't start work that depends on one of them.
- Some issues have a finished fix on a branch with no pull request yet: #12, #13 (built on #12's branch), #18, #37, #42, #43, #45, #51, #91 and #92. A comment on each names the branch and whether it still merges cleanly. Start from that branch rather than from scratch. #148 has unfinished work on `148-screenshot-catalogue-wip`.
- #117 tracks the findings of the 2026-10-26 review of the Apple app. The review itself is [docs/reviews/2026-10-26-apple-app-review.md](docs/reviews/2026-10-26-apple-app-review.md).
