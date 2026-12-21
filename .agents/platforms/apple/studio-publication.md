# Studio publication

> **What:** how an agent changes the operator's Studio draft and publishes it. **Read when:** a change must reach the phones through Studio. Sibling of [ha-operations](ha-operations.md).

A Studio publish reaches every phone, so it is a live change. It goes only through the Studio's own CLI, `scripts/studio-publish.ts` in the Studio repository (`ha-native-home-app`), never through its API or data directory.
Its contract is that repository's `docs/agent-publish.md`; change records live in the operator-provided evidence directory.

Use `<checkout>/node_modules/.bin/tsx <checkout>/scripts/studio-publish.ts <command>`, where `<checkout>` is a git worktree of that repository and the path has no `.` or `..` segment; there is no npm form. Never invoke an alternate script or write to the draft or data directory directly.
Code may read the operator-provided change record and its `studio-publish.jsonl` log.

- **Who.** A Coder lane builds the record, with before and after shots (a hosted fixture render of `base.document` and `document`), outside every repository, to the Studio repo's "The change record" contract. Then the dispatched step (orchestrator or menial) runs `check`, `apply`, `publish`; only it runs `apply`, `publish`, `rollback` and `resolve`. `status` and `check` are open to all.
- **Tool rules.** Scope guard, rollback from the saved prior copy, the log and the owner alert are the CLI's. A rollback or a change marked `owner_action` is reported to the owner with the before and after screenshots, the revisions and the security flag.
