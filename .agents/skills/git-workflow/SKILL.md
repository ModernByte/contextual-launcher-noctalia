---
name: git-workflow
description: Protected main, feature branches, PR, review, merge and mandatory version bump for this repository. Use for any Git/GitHub operation.
---

# Git Workflow Skill

## Hard rules

1. `main` is protected — no direct pushes.
2. Every change is a branch: `feat|fix|docs|chore|refactor/...`.
3. Into `main` only via **PR → review → approve → merge**.
4. Every merge that changes plugin code = version bump (`VERSIONING.md`).
5. No secrets, no local data (`data/`, `state/`) committed.
6. Never edit the shared product spec to fit an implementation.

## Lifecycle

```
issue/task-spec → branch → Conventional Commits → PR
  → review + follow-up → approve → merge
  → version bump + CHANGELOG + STATE + tag → delete branch
```

## Branch names

- `feat/context-snapshot-lock`
- `fix/extractor-timeout-cache`
- `docs/agents-state`

## PR checklist

- [ ] Acceptance from the task-spec met.
- [ ] Product invariants (`product-spec`) intact.
- [ ] QC/lint green; QA report attached for runtime code.
- [ ] Isolation held (UI never spawns/HTTP/compositor).
- [ ] Expected bump type stated.

## Bump

| Change | Bump |
|---|---|
| fix/docs/chore/refactor | PATCH |
| new feature / roadmap phase | MINOR |
| breaking state/IPC/contracts | MAJOR |
| meta only (AGENTS, skills) | none |
