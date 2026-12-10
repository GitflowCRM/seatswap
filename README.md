# Claude Accounts

A Mac app that runs the Claude desktop app on several accounts side by side, and copies Code sessions (with their sub sessions) between them.

This is an independent tool. It is not made by or affiliated with Anthropic. It reads Claude's local files, and their format may change with any Claude update.

## Requirements

- macOS 14 or later
- The Claude desktop app in `/Applications`
- Xcode with Swift 6, to build it

## Build and install

```
scripts/build-app.sh
```

Then copy `build/Claude Accounts.app` to `/Applications`.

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

## Data the app keeps

- `~/Library/Application Support/Claude Accounts/accounts.json`: the list of copies.
- `~/Library/Application Support/Claude Accounts/copies.json`: the history of copied sessions.

From each Claude copy's `config.json` the app reads only `lastKnownAccountUuid` and `lastActiveOrgUuid`. It never reads sign-in tokens.

## Tests

```
swift test
```

The tests use temporary folders. They never touch your Claude data.

## License

MIT. See `LICENSE`.
