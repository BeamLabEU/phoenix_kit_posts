# PR #21 · Actor and activity logging through core

Reviewed 2026-12-11, after the merge (`cead201`), against the code as it stands.

- **BUG - MEDIUM (fixed).** `post_actor/2` kept only `:actor_uuid` out of
  `Actor.opts/1`. Since core 3.5 that helper also returns `:impersonated_by_uuid`
  and `:acting_user_uuid`, so an administrator signed in AS a user who deleted or
  published a post was logged as that user, with no trace of who it was.
  `actor_opts/2` now passes all three to core's log. Correct when merged; core
  moved. Test: `test/integration/activity_actor_test.exs`.

Limit: `create_post/2` and `like_post/2` take no options, so `post.created` and
`post.liked` still name only the user. Left for when those functions take options.

The swap to `Activity.log/3` is right: it never raises, so dropping the rescue is safe.
