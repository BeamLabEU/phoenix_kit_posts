# PR #13 · Add PhoenixKit.SchemaPrefix for runtime named-schema support

Reviewed 2026-12-11, after the merge (`9b7de29`). No findings. Every schema file
carries the `use`, `schema_prefix_conformance_test.exs` enforces it, and nothing
in `lib/` queries a table by string name, which would bypass the prefix.
