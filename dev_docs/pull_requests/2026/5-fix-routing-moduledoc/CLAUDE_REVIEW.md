# PR #5: Fix wrong "In your Phoenix router" moduledoc example

- **Author:** mdon
- **Reviewed:** 2026-12-30, long after the merge (2026-04-11), against current `main`
- **Verdict:** right, no findings.

Documentation only. The text it added to `Web.Posts` still matches the code: the routes come from `admin_tabs/0`, and
nothing in `lib/` or `README.md` tells a host to declare them by hand.
