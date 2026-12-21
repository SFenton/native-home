# Skills

> **What:** repeatable procedures, one task each. **Read when:** a task matches one.

| Skill | Use for |
|---|---|
| [pr](pr/SKILL.md) | Shepherding a pull request from branch setup and preflight through push, CI watch, blocker remediation and complete squash merge |
| [tandem-delegate](tandem-delegate/SKILL.md) | Operator-only multi-model design, cross-review, implementation and validation |
| [validate-and-fix](validate-and-fix/SKILL.md) | Operator-only scoped issue validation and generic root-cause repair |

## Adding a skill

1. Create `.agents/skills/<name>/SKILL.md`. This folder is the one source; edit skills here.
2. Start it with frontmatter: `name`, and a `description` in the third person that says what it does and when to use it.
3. Write the procedure as numbered steps for one task. Link the rules it follows; do not restate them.
4. Link it for Claude Code in the same commit: `ln -s ../../.agents/skills/<name> .claude/skills/<name>`. The link makes it invocable (`/<name>`) and preloadable through `skills:` in an agent file.
5. Add its row to the table above.
