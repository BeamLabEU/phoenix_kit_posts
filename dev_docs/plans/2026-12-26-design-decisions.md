# Design decisions (2026-12-26)

Leftovers from the earlier review rounds of PR #28, settled with the external AI panel.
Panel: codex (GPT-6.3-Astra), grok (Grok 4.7), vibe (Mistral Large 4), kimi (K3.1 Pro; its first run stopped after CS7 and was rerun on the rest), agy (Gemini 4 Neon; its first run was refused a tool permission and was rerun told to use no tools). Each seat gave a verdict per item on a brief with file:line context; decisions below follow the arguments, not the vote count. Items marked **Max** are not built: they are data-model, hard-to-undo or visible security/policy calls.

| # | Question | Decision | Why |
|---|---|---|---|
| P1 | Tags card add/remove never saved | Chips plus hashtags in the content are the tag set, reconciled at save (adds and removes); a hashtag still in the content keeps its tag; the tag input left the post form so Enter no longer submits the post | One source of truth; all seats agreed. |
| P2 | Body-inserted files unprotected from orphan cleanup | FileReferences pair matching content `/file/<uuid>/` | Data safety without a migration; URL shape confirmed against core's URLSigner. |
| P3 | Settings read by nothing | Content length and tag count enforced at save; require-approval, allow-reposts and max-mentions controls and README rows removed (stored values left alone); hashtags past `posts_max_tags` stay plain text | Controls that promise behaviour that does not exist. Building approval would change the status model. |
| P4 | Hard-coded /posts/<slug> link | Link removed, slug shown as text; README says the public page is the host's | No package serves that route. (Same as item 8.) |
| P5 | Title/subtitle limits above varchar(255) | Ranges and hints lowered to 255; stored larger values clamped on load | Match the columns. |
| P6 | All groups unpaged, search per keystroke | Debounced search, capped list with a "refine your search" hint | Bounded without a paging design. |
| P7 | Tag filter loads every tag per handle_params | Loaded once per mount, viewer-scoped and capped; a selected tag resolved separately | Bounded; a bookmarked tag still works. |
