# dev_docs

Notes for people and agents working on this repository: reviews, plans,
handoffs, investigations. Nothing here is published: the Hex package is built
from `lib`, `priv`, `.formatter.exs`, `mix.exs`, `README.md`, `CHANGELOG.md`
and `LICENSE`. The layout follows core's (`phoenix_kit`'s `dev_docs/README.md`).

## Where a document goes

| Folder | What | Name |
|--------|------|------|
| `pull_requests/` | One folder per pull request, and nothing else. The only folder with a year level. A PR folder may also hold `FOLLOW_UP.md`: how each finding was resolved. | `{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` |
| `release_reviews/` | A review of everything since the last release, made before the next one. | `{version}/{AGENT}_REVIEW.md` |
| `reviews/` | Every other review: direct commits, a batch of merges, a topic, a week. | `{YYYY-MM-DD}-{topic}/{AGENT}_REVIEW.md` |
| `handoffs/` | A note for whoever picks the work up next: a session handoff, a bug report or a spec sent by a host application or another module. | `{YYYY-MM-DD}-{topic}.md` |
| `plans/` | The design of a change, written before or during it. | `{YYYY-MM-DD}-{topic}.md` |
| `investigations/` | The diagnosis of one bug or failure mode. | `{YYYY-MM-DD}-{topic}.md` |
| `audits/` | A pattern checked across the whole codebase at one date. | `{YYYY-MM-DD}-{topic}-audit.md` |
| `guides/` | How a part of the module works, for contributors. `AGENTS.md` links to them. | `{YYYY-MM-DD}-{topic}.md` |

`todos.md` is the one other file that may sit directly in `dev_docs/`.
Everything else goes into a folder.

## Reviews

- **Each agent writes its own file** (`CLAUDE_REVIEW.md`, `CODEX_REVIEW.md`,
  `GEMINI_REVIEW.md`, …) and never edits another agent's. Agents reviewing the
  same thing share the folder.
- **A release review** is filed under the version it is for, bare as the tags
  are: `release_reviews/0.10.0/`. When the same agent reviews the same thing a
  second time, the later file carries the date: `CLAUDE_REVIEW_2026-09-16.md`.
- **A review with no release and no single PR** is filed by the day of the
  review: `reviews/2026-12-20-direct-commits/`. No year level.
- **A review of several PRs at once** writes one file per PR under
  `pull_requests/`, and its summary under `reviews/`.
- Severities: `BUG - CRITICAL/HIGH/MEDIUM`, `IMPROVEMENT - HIGH/MEDIUM`,
  `NITPICK`.
