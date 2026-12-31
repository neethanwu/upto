<p align="center">
  <br>
  <img src="assets/icon.png" width="80" alt="upto icon">
  <br>
</p>

<h1 align="center">upto</h1>

<p align="center">
  macOS menu bar app for AI service health, local dev servers, and coding agent token usage.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.10-F05138" alt="Swift 5.10">
  <img src="https://img.shields.io/badge/License-MIT-blue" alt="License: MIT">
</p>

## Features

- **Service health** — a color-coded triangle in the menu bar (green/orange/red/gray), with the affected components listed per service and a notification when a service changes state
- **Any status page** — Claude, OpenAI, xAI/Grok and Google/Gemini are built in; paste a Statuspage, RSS or Google Cloud status URL to add another
- **Dev servers** — what is listening on which port, in which project and git branch, for how long, with open and stop buttons
- **Agent token usage** — tokens and sessions for each coding agent, for today or the last 3 to 30 days
- **Light and dark mode** — follows the system
- **Light on resources** — polls slowly while the popover is closed, and reads only what is new

## Install

Download the latest `.dmg` from [Releases](https://github.com/neethanwu/upto/releases), open it, and drag **UpTo.app** to Applications.

> upto runs as a menu bar app — look for the triangle icon in your menu bar after launching.

## Build from Source

Requires **Xcode 16+** and **macOS 14+**.

```bash
git clone https://github.com/neethanwu/upto.git
cd upto

# Run locally (ad-hoc signed)
make run

# Or build a release bundle
make build
make bundle
```

### Signed Release Build

If you have a Developer ID certificate:

```bash
# Set your signing identity
export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"

# Build, sign, create DMG, and notarize
make release
```

## How It Works

### Service health

Status pages are checked every 60 seconds. The menu bar icon shows the worst status of all services.

- **Atlassian Statuspage** — `/api/v2/summary.json` (Claude, OpenAI, GitHub, etc.)
- **RSS feeds** — open and resolved incidents (xAI/Grok)
- **Google Cloud** — `/incidents.json`, filtered for Gemini and Vertex AI

### Token usage

upto reads the session files the agents keep on this Mac. Nothing is sent anywhere.

| Agent | Read from | Notes |
| --- | --- | --- |
| Claude Code | `~/.claude/projects`, `~/.config/claude/projects` | Includes subagents |
| Codex | `~/.codex/sessions`, `~/.codex/archived_sessions` | Needs a Codex version that writes `token_usage_record`. First seen in 0.153.4; sessions from 0.147 and older are not counted |
| Antigravity | `~/.gemini/antigravity/conversations`, `~/.gemini/antigravity-cli/conversations` | |
| Grok Build | `~/.grok/sessions`, `~/.grok/agent-host/sessions` | Written from its documented format; not yet tested on real sessions |

- The number next to an agent is **input + cache writes + output**. Cache reads are shown separately: agents re-read the whole conversation on every step, so including them would bury everything else.
- Agents write the same response to disk several times. Each response is counted once, by its id.
- Counts are kept in `~/.upto/cache/usage.sqlite` for 32 days. Deleting that file makes upto read the history again.

## Checks

```bash
make test     # unit tests
make verify   # TLA+ models, needs Java 11+
```

`formal/` holds two TLA+ models. `UsageIndex` covers counting while files are being written, compressed or rewritten, and while upto crashes or scans twice at once: no response is counted above its true size, and every line still in the file ends up counted. `RefreshGate` covers refreshes: one at a time, and no request lost. The `Broken_*.cfg` configurations each remove one safeguard and must fail. The unit tests replay the same steps against the Swift code, because a model says nothing about the code by itself.

## Project Structure

```
UpTo/
├── UpToApp.swift     # App entry, menu bar item
├── Models/           # Observable state: services, dev servers, usage
├── Providers/        # Status page parsers
├── Services/         # Listening processes, git branches
├── Support/          # Polling
├── Usage/            # Session file readers, parsers and the usage index
├── Views/            # Popover
└── Utilities/        # Colors, menu bar icon
Vendor/CZstd/         # zstd decoder, for the session files Codex compresses
formal/               # TLA+ models
Tests/
```

## Credits

Agent logos are from [Lobe Icons](https://github.com/lobehub/lobe-icons) (MIT) and belong to their owners. Decompression is [zstd](https://github.com/facebook/zstd) (BSD).

## License

[MIT](LICENSE)
