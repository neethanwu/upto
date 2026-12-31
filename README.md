<p align="center">
  <br>
  <img src="assets/icon.png" width="80" alt="upto icon">
  <br>
</p>

<h1 align="center">upto</h1>

<p align="center">
  macOS menu bar app for coding agents: which one needs you, what they use, the servers they start, and the services they depend on.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.10-F05138" alt="Swift 5.10">
  <img src="https://img.shields.io/badge/License-MIT-blue" alt="License: MIT">
</p>

## Features

- **Agents** — every open session of your coding agents: which one waits for you, which are at work, and how full their context is. An orange dot in the menu bar and a notification tell you when one has waited for ten seconds; a click brings its window to the front
- **Token usage** — tokens and sessions for each agent, for today or the last 3 to 30 days, and how much of your Claude, Codex or Antigravity plan is used
- **Dev servers** — what is listening on which port, in which project and git branch, for how long, and which agent started it. Servers left running by agents that have quit are grouped, with one button to stop them all
- **Service health** — a color-coded triangle in the menu bar (green/orange/red/gray), with the affected components listed per service and a notification when a service changes state
- **Any status page** — Claude, OpenAI, xAI/Grok and Google/Gemini are built in; paste a Statuspage, RSS or Google Cloud status URL to add another
- **Light and dark mode** — follows the system
- **Updates** — a line in the popover when there is a new release. A click installs it; nothing is installed by itself
- **Light on resources** — polls slowly while the popover is closed, and reads only what is new

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/neethanwu/upto/main/install.sh | bash
```

To update, click the line that appears in the popover, or run the same command again. [The script](install.sh) behind both checks that the app is signed by its developer before it replaces anything.

Or download the latest `.dmg` from [Releases](https://github.com/neethanwu/upto/releases), open it, and drag **UpTo.app** to Applications. Needs macOS 14 or later and Apple silicon.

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

Everything about agents is read from what they keep on this Mac. upto sends none of it anywhere, and goes online for three things only: the status pages, once a day the latest release on GitHub, and the limits of your plan, for which it runs [the agent's own command](#plan-limits).

### Agents

| Agent | Open sessions | Working or waiting | Context | Tokens |
| --- | :-: | :-: | :-: | :-: |
| Claude Code | ✓ | ✓ | ✓ | ✓ |
| Codex | ✓ | ✓ ¹ | ✓ | ✓ |
| Grok Build | ✓ | ✓ ² | ✓ ² | ✓ ² |
| Antigravity | ✓ | ✓ ² | | ✓ |
| OpenCode, Copilot CLI, Gemini CLI, Pi | ✓ | | | ✓ ² |
| Cursor CLI, Amp | ✓ | | | |

¹ Codex doesn't record that it is asking for approval, so it shows as working then. Its questions do show as waiting.<br>
² Written from the agent's file format and tested on samples, not yet on real sessions. Reports are welcome.

- Claude Code doesn't say how large a conversation may get. upto compares with the largest size at which it compacted one in the past week, so the percentage only appears after that has happened.
- Clicking a session brings its app to the front, and in the Rex terminal its tab and pane as well. macOS asks once whether upto may control Rex. In other apps you still have to find the tab yourself. A session inside a detached tmux has no window to show.
- To find that window, upto reads the variables listed in [`SessionWindow.swift`](UpTo/Agents/SessionWindow.swift) from the session's environment.
- To tell which agent started a server, upto looks for variables such as `CLAUDECODE` in the server's environment. It reads the variables listed in [`ProcessOrigin.swift`](UpTo/Agents/ProcessOrigin.swift) and no others.
- A server counts as left running when the session that started it has ended or, if the agent doesn't name its session, when no process of that agent is old enough to have started it.

### Service health

Status pages are checked every 60 seconds. The menu bar icon shows the worst status of all services.

- **Atlassian Statuspage** — `/api/v2/summary.json` (Claude, OpenAI, GitHub, etc.)
- **RSS feeds** — open and resolved incidents (xAI/Grok)
- **Google Cloud** — `/incidents.json`, filtered for Gemini and Vertex AI

### Token usage

| Agent | Read from | Notes |
| --- | --- | --- |
| Claude Code | `~/.claude/projects`, `~/.config/claude/projects` | Includes subagents |
| Codex | `~/.codex/sessions`, `~/.codex/archived_sessions` | Needs a Codex version that writes `token_usage_record`. First seen in 0.153.4; sessions from 0.147 and older are not counted |
| Antigravity | `~/.gemini/antigravity/conversations`, `~/.gemini/antigravity-cli/conversations` | |
| Grok Build | `~/.grok/sessions`, `~/.grok/agent-host/sessions` | |
| OpenCode | `~/.local/share/opencode/opencode*.db` | Version 1.2 and later |
| Copilot CLI | `~/.copilot/session-state` | Needs a version that writes `session.usage_record` |
| Gemini CLI | `~/.gemini/tmp/*/chats` | |
| Pi | `~/.pi/agent/sessions` | |

- The number next to an agent is **input + cache writes + output**. Cache reads are shown separately: agents re-read the whole conversation on every step, so including them would bury everything else.
- Agents write the same response to disk several times. Each response is counted once, by its id.
- Agents not opened in the last 30 days are left out.
- Counts are kept in `~/.upto/cache/usage.sqlite` for 32 days. Deleting that file makes upto read the history again.

### Plan limits

| Agent | Read from |
| --- | --- |
| Claude Code | `cachedUsageUtilization` in `~/.claude.json`, which `claude -p "/usage"` brings up to date |
| Codex | The session files. Codex notes its limits there after every request |
| Antigravity | `agy usage --json` |
| Grok Build | Not shown yet: `grok usage` doesn't answer for every account |

- These commands ask their own service with the login the agent already has. They don't start a conversation or use up any of your plan. upto never sees the login.
- They run only while the Usage tab is open, at most every 15 minutes, or when you press refresh.
- A limit for some models only, such as Claude's weekly one for a single model, appears once it is in use.
- Claude Code documents neither the command nor the file. Should they change, its limits disappear and everything else keeps working.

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
├── Agents/           # Open sessions, alerts, who started a process
├── Models/           # Observable state: agents, usage, dev servers, services
├── Providers/        # Status page parsers
├── Services/         # Listening processes, git branches
├── Support/          # Polling, notifications, the update notice
├── Usage/            # Session file readers, parsers, the usage index and plan limits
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
