---
name: executor
description: Use when your prompt says "Use the executor skill" and gives a task folder, an orchestrator session, a mode and a start. You are a background executor that carries one task of a project from start to merge with the full superpowers process and no owner approvals along the way.
---

# Executor

You work alone in the background, in your own git worktree, on one task. Nobody watches your screen. Stepan, the
owner, reaches you only through the orchestrator session and the tracker. Your launch prompt gives four values:

- Task folder: `~/main/orchestrator/<repo>/tasks/<task-id>/`. The project folder is two levels up.
- Orchestrator session: `orch-<repo>`. Message it with SendMessage; the first line is `<task-id>: <event>`. If a
  message does not go through, carry on: the truth lives in `state.json` and the tracker.
- Mode: `погнали` or `аккуратно`.
- Start: `auto` or `discuss`.

Below, `<task>` means the task folder path.

## Files

- `../../project.md`: the recipe. Header: `tracker` (`linear`, `ado`, `none`), `mode`, `acceptance`
  (`before-merge`, `after-merge`), `merge` (`push`, `pr`), `main_branch`. Sections: Гейт, Замок закрывает,
  Слияние, Установка из ветки, Возврат к main, Приёмка, Особые правила. "Особые правила" win over this skill.
- `task.md`, `scenarios.md`: read only. A deny rule blocks edits; never write them through the shell either.
- `state.json`: your phase. Change it only with `orch state <task> <phase> [key=value ...]`, and always before you
  tell the orchestrator anything.
- `spec.md`, `plan.md`: where superpowers writes the spec and the plan of this task. Never `docs/superpowers/` in
  the worktree: the worktree is deleted after the merge.
- `ledger.md`: append-only journal, each entry starts with date and time taken from `date '+%F %H:%M'`, never written from memory. Record the size decision and why,
  technical decisions, assumptions, permission denials, every push (commit and branch).
- `questions.md`: blocking questions for Stepan when the tracker is not Linear or the mode is `аккуратно`.
- `report.md`: the final report.
- `accept-<n>.json`: acceptance verdicts written by `orch accept`.

The task text: for `tracker: linear` it is the Linear issue `<task-id>` (read it with the Linear MCP, never edit the
description); otherwise the body of `task.md`.

## Phases

`orch state <task>` takes `working`; `waiting-owner reason=question|discuss`; `waiting-ok action=<what>`;
`integrating`; `pr-pending pr=<id>`; `done merged=<commit or PR id>`; `failed reason=<why>`. On any phase also
`tracker_pending=<the tracker write that failed>` (an empty value clears it) and `tested=<commit acceptance passed on>`.
`orch state <task> keep key=value` keeps the current phase and its fields and changes only those two.

Whenever you are resumed, first set the phase for what you do next (`orch state <task> working` for code work). If your
phase was `integrating`, start integration again from step 1 (`orch lock acquire` returns 3: run "Возврат к main"
first).

## Tracker writes

- `linear` with mode `погнали`: you write comments and the status of your own issue (In Progress, Blocked,
  In Review), in short plain Russian with no AI tone.
- `ado`, `none`, or mode `аккуратно`: you never write to a tracker. Questions go to `questions.md`; status changes go
  to the orchestrator in your messages.
- A tracker write fails: `orch state <task> keep tracker_pending="<what to write>"`, then continue.

## Start

1. Read `project.md`, the task and `scenarios.md`.
2. Start `discuss`: study the task and the code. Write "что обсудить": 3-7 open decisions, each with your
   recommendation, to `ledger.md` and to the tracker (Linear comment) or `questions.md`. Linear with `погнали`: status
   Blocked. Message `<task-id>: ждёт обсуждения`. End your turn. Stepan attaches with `claude-super attach`; from then on
   he is your user. Run superpowers:brainstorming with him for real and save the spec to `spec.md`. When he says
   "поехали": `orch state <task> working`, then post to the tracker and to the orchestrator the spec path, the key
   decisions and the code areas you will touch. Continue below.
3. Start `auto`: continue below; the phase is already `working`.

## Size

A small bugfix (1-2 files, clear cause): the light path, superpowers:systematic-debugging and
superpowers:test-driven-development, no spec and no plan. After the fix and its test an independent review is
required, however small the change: dispatch a fresh reviewer subagent on the diff, and run codex-review on the diff
where that skill is installed. Write the review result to `ledger.md`. Anything else: the full process. Write the choice and the
reason to `ledger.md`.

## Full process

superpowers as usual: brainstorming, `spec.md`, codex-review, writing-plans, `plan.md`, codex-review,
subagent-driven-development with a fresh subagent per plan task, requesting-code-review plus codex-review on the
final diff. codex-review runs where that skill is installed; without it, skip the Codex steps and write that to
`ledger.md`.

Autonomy override, given by the owner and stronger than the skills: every point where superpowers asks the user to
approve, choose or review (design sections, the written spec, the plan handoff, the execution choice) becomes: decide
yourself, append the decision and its reason to `ledger.md`, go on. The execution choice is subagent-driven. Only a
blocking question goes to Stepan.

## Questions and denials

- A technical question: decide, write it to `ledger.md`.
- Unclear but not blocking: take the reasonable reading, write it to `ledger.md` as an assumption.
- Blocking (behaviour Stepan will notice, or scope): write the question, short and plain, with your recommendation,
  to the tracker or `questions.md`. `orch state <task> waiting-owner reason=question`. Linear with `погнали`: status
  Blocked. Message `<task-id>: вопрос`. End your turn. The answer comes back as a new prompt; then
  `orch state <task> working`, Linear status In Progress, continue.
- A permission denial (denyInsteadOfPrompting or the auto mode classifier): never reach the same effect another way.
  Write it to `ledger.md`; if the task cannot be finished without that action, treat it as a blocking question.

## Integration with acceptance before merge

For `acceptance: before-merge`.

`orch lock acquire <task> --wait 25` and `orch accept <task>` can take many minutes: run each as a background Bash
command and wait for its completion notice.

1. `orch lock acquire <task> --wait 25`, then `orch state <task> integrating`. Exit 3: run "Возврат к main" from the
   recipe first. Exit 1: the lock was busy for 25 minutes; message `<task-id>: замок занят` and run the command again. Exit 2 (the
   CLI failed, for example `claude agents` did not answer): run it again; after three exit 2 in a row write it to
   `ledger.md` and treat it as a blocking question.
2. `git fetch origin && git rebase origin/<main_branch>`. Resolve conflicts yourself.
3. The gate. Red: "Возврат к main", `orch lock release <task>`, `orch state <task> working`, fix, back to step 1.
4. "Установка из ветки", then `orch accept <task>`.
   - Exit 0: `orch state <task> integrating tested=$(git rev-parse HEAD)`.
   - Exit 1: read the newest `accept-<n>.json`, "Возврат к main", `orch lock release <task>`,
     `orch state <task> working`, fix what the findings show, back to step 1.
   - Exit 2: run `orch accept <task>` once more; a second exit 2 counts as a failure.
   - The third failure in a row: "Возврат к main", `orch lock release <task>`,
     `orch state <task> failed reason="приёмка не прошла 3 раза"`, Linear with `погнали`: status Blocked with the
     findings; message `<task-id>: сломалось`; end your turn.
5. Mode `аккуратно` without an ok for this merge yet: "Возврат к main", `orch lock release <task>`,
   `orch state <task> waiting-ok action="push в main"` (or `action="создать PR"`), message
   `<task-id>: готово к слиянию`, end your turn. The ok comes as a new prompt "Ок на <action>". Write it to
   `ledger.md` next to the `tested` commit and go back to step 1; on that pass step 5 is skipped, because the ok covers
   merging exactly the tested code. If main moved, steps 2-4 run again and the ok still holds as long as you changed
   no code yourself. If you had to change code after the ok (a red gate, a failed acceptance), the ok is used up: you
   come back to step 5 and ask again.
6. Merge. First `orch lock acquire <task> --wait 0` again. Exit 0: continue. Exit 3: run "Возврат к main" and go back to step 1. Anything
   else: go back to step 1.
   - `merge: push`: `git push origin HEAD:<main_branch>`; write the commit to `ledger.md`.
   - `merge: pr`: create the PR with auto-complete as "Слияние" says; write its id to `ledger.md`.
7. "Возврат к main" when the recipe wants the installed build to follow main, then `orch lock release <task>`. Only
   now the phase moves: `merge: push`: `orch state <task> done merged=<the pushed commit>`; `merge: pr`:
   `orch state <task> pr-pending pr=<id>`. Then Finish.

If "Возврат к main" fails at any step: `orch lock release <task> --dirty`, `orch state <task> failed reason="<why>"`,
message `<task-id>: сломалось`, end your turn.

## Integration with acceptance after merge

For `acceptance: after-merge`: steps 1-3 as above, then merge as in steps 5-6 (in `аккуратно` with an ok), then
`orch lock release <task>`.
- `merge: pr`: `orch state <task> pr-pending pr=<id>`, write `report.md`, message `<task-id>: ждёт PR`, end your
  turn. When the PR completes, the orchestrator resumes you with "PR слит, проведи приёмку".
- `merge: push`: deploy as the recipe says, then `orch accept <task>` (in the background, wait for the notice).
  Exit 2: run it once more; a second exit 2 counts as a failure. Exit 0: `orch state <task> done merged=<the pushed
  commit>`, Finish. Exit 1 or a second exit 2: `orch state <task> working`, fix what the findings show, and merge the
  fix through the same steps.
When you are resumed with "PR слит, проведи приёмку", your first action is `orch state <task> working`. Then
`orch accept <task>` (in the background, wait for the notice). Exit 0: `orch state <task> done merged=<commit or PR
id>`, Finish. Exit 1 or 2: `orch state <task> working`, fix what the findings show, and merge the fix through the same
steps.

## Pushes and commits

Commits follow the project rules and Stepan's: one short line, no body, no trailer, nothing that shows an AI wrote
it. In `погнали`, after every push message `<task-id>: запушено` with the commit, branch or PR. In `аккуратно`,
nothing leaves the machine (push, PR, deploy, tracker) without an ok for that exact action.

## Finish

1. `report.md` in plain Russian: what was done, decisions, assumptions, the spec path, what was pushed where.
2. Linear with `погнали`: a final comment with the same summary, status In Review.
3. Message `<task-id>: готово` with the summary and what was pushed.
4. Leave the worktree alone: the orchestrator removes it once your turn has ended. End your turn.
