# Agent action logs

One file per working session, per tool. These are the curated, human-readable record of what an AI coding tool (or a person) did in this repo outside of what `git log` already shows: commands run against Docker, tests run and their results, decisions taken, questions asked and answered, and anything retracted.

Status: the format below is in use from 2026-11-27. Making it mandatory for every tool is part of [`../LLM_GUARDRAILS_PROPOSAL.md`](../LLM_GUARDRAILS_PROPOSAL.md) (proposed, not yet enforced).

## File name

```
docs/agent-log/<YYYY-MM-DD>_<tool>_<model>.md
```

Examples: `2026-11-27_claude-code_claude-fable-5-2.md`, `2026-12-02_codex_<model>.md`, `2026-12-05_human.md`.

A separate file per session and tool means two tools working on two branches never edit the same log file, so logs don't cause merge conflicts.

## What goes in

1. **Header:** date, tool, model (and effort if the tool has one), branch, starting commit.
2. **Actions table:** one row per action that changed something or produced a result worth keeping.

   | # | Time | Action | Command / files | Result |
   |---|---|---|---|---|

   - Record failures and retractions as rows. A log that only shows successes can't be trusted.
   - If the model changes mid-session, add a row saying so, and attribute rows before and after accordingly.
   - Times are local. Leave the time blank when it wasn't recorded; don't guess.
3. **Decisions:** what was decided, by whom (user or agent), and why.
4. **State at end of session:** branch, last commit, uncommitted files, Docker state (anything left running or created).
5. **Handoff:** the next step, what is blocked on the user, and known risks. The next tool, whichever it is, starts by reading this section of the most recent log.

## What stays out

- Secrets, tokens, personal details.
- Raw tool-call dumps. Those belong in `.agent-log/raw/` (gitignored) if a tool can write them automatically.
- Claims that weren't checked. Say "not verified" when something wasn't.

## Relation to commits

Every agent-made commit carries an `Agent:` trailer naming the tool and model that made it (for example `Agent: claude-code/claude-fable-5-2 effort=high`). The log explains the work; the trailer makes it searchable:

```bash
git log --format='%h %ad %(trailers:key=Agent,valueonly) %s' --date=short
```
