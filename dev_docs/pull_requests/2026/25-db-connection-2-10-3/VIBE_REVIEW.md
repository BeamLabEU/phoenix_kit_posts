# PR #25 · Update db_connection to 2.10.3 (security advisory EEF-CVE-2026-133555)

Scope reviewed: `8e6f4df` + merge `20eafc2` — a one-line `mix.lock` change.

## Findings

No defects found.

- The lock entry is db_connection 2.10.3 with both checksums and metadata
  intact; it is a transitive dependency (via `ecto_sql` 3.15.0 and `postgrex`
  0.23.0, both requiring `~> 2.9`, satisfied by 2.10.3), so no `mix.exs` pin is
  needed — adding one would only narrow hosts unnecessarily.
- `mix precommit` runs `deps.unlock --check-unused` and `mix hex.audit`: both
  clean, no retired packages, no remaining advisories against the locked set.
- Full suite passes on the merged tree: 163 tests / 0 failures against
  PostgreSQL.

## Gate

`mix precommit` green on the merge tree.
