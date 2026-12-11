# PR #2 · Add phoenix_kit to extra_applications for auto-discovery

Reviewed 2026-12-11, long after the merge (`ae6be39`), against the code as it stands.

- **BUG - HIGH (already fixed, `4dd1756`).** The PR also committed
  `{:phoenix_kit_comments, path: "../phoenix_kit_comments"}` beside the existing
  Hex entry for the same app, which no checkout without that sibling could
  resolve. It was removed before 0.1.1.

`:phoenix_kit` in `extra_applications` is right and still there. Note that
`core_pin_conformance_test.exs` guards only the `:phoenix_kit` requirement; a
committed `path:` for another dependency would still get past it.
