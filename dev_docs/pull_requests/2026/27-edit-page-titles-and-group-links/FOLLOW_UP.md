# Review follow-up

The PR was merged as `185db22`.

- **`create_post/2` with atom keys: fixed.** It and `create_group/2` now share
  `put_owner/2`, which turns every key into a string before adding the owner, as
  `schedule_post/4` already did. This replaces the key check the PR added to
  `create_group/2`. Test: `test/integration/create_attrs_test.exs`.
- **`page_heading`:** BeamLabEU/phoenix_kit#1105 was merged on 2026-12-11 but is
  not released. Until that core release, the post edit page has no header link
  back to the post.
