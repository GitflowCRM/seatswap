# Seatswap

Seatswap is a Mac app that runs the Claude desktop app on several accounts side by side, and copies Code sessions (with their sub sessions) between them.

This is an independent tool. It is not made by or affiliated with Anthropic. It reads Claude's local files, and their format may change with any Claude update.

## Install

1. Download the DMG from Releases.
2. Open it and drag Seatswap to Applications.

Releases are signed and notarized, so macOS opens them normally.

## Requirements

- macOS 14 or later
- The Claude desktop app in `/Applications`

## Build from source

You need macOS 14 or later and full Xcode 16 or later with the Swift 6 toolchain. The command line tools from `xcode-select --install` are not enough, because the tests need XCTest.

```
git clone https://github.com/GitflowCRM/seatswap.git
cd seatswap
swift test
scripts/build-app.sh
```

Then copy `build/Seatswap.app` to `/Applications`.

To make a DMG for your own use, run `scripts/make-dmg.sh 0.1.0 --adhoc`. It writes `build/Seatswap-0.1.0.dmg` and prints its sha256. This build is not notarized, so macOS blocks the first open. Right-click Seatswap and choose Open, or run `xattr -dr com.apple.quarantine /Applications/Seatswap.app`.

A signed and notarized release needs `SEATSWAP_SIGN_IDENTITY` (a Developer ID Application identity) and `SEATSWAP_NOTARY_PROFILE` (a `notarytool` keychain profile). Set both and run `scripts/make-dmg.sh <version>`.

### Demo mode

Demo mode shows fake accounts and sessions, so you can take screenshots without private data. It never reads or writes your real folders, and it never starts or stops Claude.

```
swift run seatswap-demo-data /tmp/seatswap-demo
open build/Seatswap.app --args --demo /tmp/seatswap-demo
```

To open one screen straight away, add `--demo-screen accounts`, `copy`, `progress` or `new`. `scripts/screenshots.sh <out dir>` uses these to take the four screenshots below.

The folder must be new or empty. Which accounts show as running comes from `demo-state.json` in that folder.

## How it works

- Each copy of Claude is the normal Claude app started with `--user-data-dir=<folder>`. Every copy has its own data folder and its own sign-in.
- When you sign a new copy in, sign out of claude.ai in your browser first, or use a private window. Otherwise the copy picks up the browser's account.
- Code sessions live in `<data dir>/claude-code-sessions/<account>/<org>/`. Their transcripts live in `~/.claude/projects`.
- Copying forks the transcripts under new ids, so two copies never share a file. The original session is never changed.
- Restart the target copy to see the copied sessions.
- If a session was saved under two folder paths, the newest transcript file is used.

## Limits

- In the Dock, every copy shows as Claude.
- Sessions that claude.ai lists but that are not saved on this Mac cannot be copied.
- A session that changed in the last 60 seconds is refused. Stop it first.

## Screens

**Accounts.** Open or restart each copy. Create a new copy with a name, an icon and a data folder. Rename it, change its icon, or remove it. Removing deletes the app only. The data folder stays.

**Copy sessions.** Pick a source and a target copy. Search the list, page through it and open the sub sessions. A warning shows when a session was already copied to the target. A progress bar shows the copy, and you can cancel it. A cancelled copy removes everything it added.

## Screenshots

![Accounts](docs/screenshots/accounts.png)

![Copy sessions](docs/screenshots/copy-sessions.png)

![Copy progress](docs/screenshots/copy-progress.png)

![New Claude](docs/screenshots/new-claude.png)

## Data the app keeps

- `~/Library/Application Support/Seatswap/accounts.json`: the list of copies.
- `~/Library/Application Support/Seatswap/copies.json`: the history of copied sessions.

From each Claude copy's `config.json` the app reads only `lastKnownAccountUuid` and `lastActiveOrgUuid`. It never reads sign-in tokens.

## Tests

```
swift test
```

The tests use temporary folders. They never touch your Claude data.

## License

MIT. See `LICENSE`.
