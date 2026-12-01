# Review follow-up

- The source check now compares the number of Leaf references with the number of inspected tags in each file. A regression case covers an unrelated component named `leaf_editor` by ID.
- The integration test name identifies the live session mount hook it exercises.
- The README lists the supported core range and the core, Leaf and browser asset requirements for the editor’s nonce support. The media hook comment identifies the editor by component ID.
- The merge keeps main’s complete lockfile, including Leaf 0.13.8.

All 160 tests passed with PostgreSQL and main’s dependency versions. A temporary extra Leaf tag containing a quoted closing brace in its ID expression also confirmed that the source check reports a render it cannot parse. The nonce tests exercise the rendered markup and the mount hook. Browser enforcement was outside this verification.
