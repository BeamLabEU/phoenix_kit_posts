# PR #26 · Forward page nonces to the post editor

The editor passes the script and style nonces separately to Leaf, including when core restores them from the live session. The helper feature-detects the core API, preserving the existing PhoenixKit and Leaf requirements.

## Findings

- **IMPROVEMENT - MEDIUM**. The source check could silently skip a Leaf opening tag its pattern failed to parse, provided it found another valid render. It also treated an unrelated component with an ID containing `leaf_editor` as a Leaf render.
- **NITPICK**. The connected-render test name implied it opened a socket. It exercises core’s mount hook and the real editor template in the test process.
- **NITPICK**. The README listed the old PhoenixKit 1.x requirement and omitted the versions hosts need for nonce-only styles. The media hook comment still named the previous editor wrapper.

The PR lock conflicted with main on Leaf. Main already contained the required core, db_connection, Etcher and Fresco entries, along with a newer compatible Leaf.
