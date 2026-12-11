# PR #23 · Wiki links in the post editor, and Leaf 0.10 as a direct dependency

Reviewed 2026-12-11, after the merge (`0f335de`) and its follow-ups (`ed90a8e`,
`b399321`, `3116273`). No new findings. The points that matter hold in the code:
the link target is resolved again on the server, always through
`Access.list_opts/1`; target count and size are bounded; and Leaf messages the
view does not know are ignored, not a crash. See `VIBE_REVIEW.md` for the bugs
found and fixed there.
