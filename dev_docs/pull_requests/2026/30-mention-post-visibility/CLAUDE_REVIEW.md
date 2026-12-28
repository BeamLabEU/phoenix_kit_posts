# PR #30: Fix mention notifications reaching people who cannot open the post

- **Author:** alexdont
- **Reviewed at:** `087667aa9`, 2026-12-28, based on current `main` (`c0332de`)
- **Verdict:** good to merge with the fix below.

## What was checked

- **The rule is the post page's own:** module on, `posts` key, then `Access.can_view_post?/2`, which `Web.Details` asks
  too. The query selects every field that function reads.
- **It fails closed:** no person, an unknown one, a bad uuid or a raise all answer "none".
- **It works on the current core floor** (3.14.1): the callback is looked up by core, nothing new is called.

## Findings

### BUG - MEDIUM: with the role switcher on, people who may open the post were not told (fixed)

`viewer_scope/1` built `Scope.for_user(user)`. A user read by uuid carries no session, so with `role_switcher_enabled`
the scope holds only their **default** role. Someone whose second role has the `posts` key got no bell and no email,
where before this PR they got a ping. The scope now holds every role (`narrow: false`). Core had the same gap in its
own handlers (phoenix_kit #1137, fixed there on merge).

### NITPICK: a deactivated account still counted as someone who may open the post (fixed)

Both are locked by tests in `mention_visibility_test.exs`, seen failing without the fix.

### Later: one helper instead of two

Core has `PhoenixKit.Mentions.viewer_scope/1` since #1137, unreleased. Once the core floor is above 3.14.1, the
private `viewer_scope/1` here can go.

## Tests

Full suite on a fresh database: 311 tests, 0 failures. The two `PermissionsTest` backfill failures the PR mentions do
not appear there. `mix precommit` passes.
