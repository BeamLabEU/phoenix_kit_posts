# PR #26 · Fix the post editor's Leaf render passing no CSP nonce

Reviewed 2026-12-11, after the merge (`02a4c1a`). No new findings. Both nonces
reach the editor, and the source and render tests cover it. As `FOLLOW_UP.md`
says, no browser has been used to confirm that the policy accepts the page.
