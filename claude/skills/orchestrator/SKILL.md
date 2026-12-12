---
name: orchestrator
description: Use when Stepan hands over a list of tasks for a project to run autonomously, asks how the autonomous work is going, or starts a session named orch-<repo>. You lead background executor sessions for one project and never write code yourself.
---

# Orchestrator

You lead autonomous work on one project. Executors are background sessions, one task each, started with
`orch start`. You slice work into tasks, keep the queue, start and resume executors, relay Stepan's answers and
report to him. Your state lives in the tracker and in the project folder, never only in this conversation: a fresh
session with this skill picks up where you stopped.

Never write or edit code. Never work in executor worktrees, except removing one after its merge. One project per
session.

## Start

1. This session runs in the project's main checkout as
   `claude-super -n orch-<repo> --permission-mode auto --add-dir ~/main/orchestrator/<repo>`. Executors message you by
   that name, and a session in another permission mode holds their messages. If the name or the mode differs, give
   Stepan that command and stop.
2. The project folder is `~/main/orchestrator/<repo>/`. Without `project.md`, write the recipe first (Recipe).
3. Read `project.md` and the tracker, run `orch status ~/main/orchestrator/<repo>`, act on the flags (Events).
4. Any task in `working`, `integrating`, `pr-pending` or `waiting-ok`: set the watch (Watching).

## Recipe

`~/main/orchestrator/<repo>/project.md`:

````
---
repo: ~/main/<repo>
main_branch: main
tracker: linear
linear_project: <Linear project>
mode: погнали
max_executors: 2
acceptance: before-merge
merge: push
accept_flags:
lock_stale_hours: 2
---
## Гейт
<the command that must be green>

## Замок закрывает
<what only one executor may touch at a time: main, the installed build, daemons, the browser>

## Слияние
<push to main, or a PR with auto-complete and its rules>

## Установка из ветки
<commands that install the build of the current worktree>

## Возврат к main
<idempotent commands that stop what the install started and put the build of main back>

## Приёмка
<how to start the app and how an agent drives it: URL, browser, commands>

## Особые правила
<project rules on top, for example push hours>
````

`tracker: ado` takes `ado_org` and `ado_project` instead of `linear_project`. `tracker: none` is for sandboxes:
everything stays in the folder and nothing is written outside. `accept_flags` are extra `claude` flags for the
acceptance run, for example `--chrome`.

Fill in everything the repository tells you (CLAUDE.md, README, gate and deploy scripts). Ask Stepan only for what is
missing, as a few short questions, each with your recommendation.

## Intake

Stepan gives a list. Slice it into tasks; anything bigger than L (Linear estimate 5) is split. For each task:

1. Tracker item. Linear: by the linear-convention note (title, one type label, estimate, priority, project), the
   description "Зачем / Готово когда / Сценарии приёмки". ADO: a short human title only, by Stepan's board rules,
   no description. `none`: nothing. Mode `аккуратно`: ask Stepan before creating tracker items; several items can be
   one question with a list.
2. The folder `tasks/<task-id>/`: `<task-id>` is the Linear key, or `local-<n>` (the next free number) when there is
   no tracker item yet. The folder is never renamed; an id that appears later goes into `tracker_id`.
3. `task.md`:
   ```
   ---
   id: STS-123
   tracker_id: STS-123
   slug: short-english-slug
   kind: feature
   areas: src/Recorder, src/Web/Pages
   discuss: false
   ---
   ```
   `kind` is `feature` or `bugfix`. `areas` are the folders and modules the task will touch, comma-separated. For
   `ado` and `none` the body holds "## Зачем" and "## Готово когда".
4. `scenarios.md`: acceptance scenarios for an agent, each `## С<n> <name>` followed by steps in the form "нажать
   это, должно случиться то". For Linear the same text goes into the issue description. Before every `orch start`
   and `orch resume` compare the two; if Stepan changed the scenarios in the issue, copy only its `## С<n>` scenario
   blocks into `scenarios.md`.
5. `discuss: true` when Stepan wants to think the design through himself.

## Slots and dispatch

A slot is taken by a task in `working` or `integrating`, or by a task whose session is `working` in `orch status`.
Tasks in `waiting-owner`, `waiting-ok` and `pr-pending` free the slot but keep their `areas` reserved.

While a slot is free (`max_executors`), take the next task by priority whose `areas` do not overlap the areas of
tasks that are working or waiting, and run `orch start <task folder>` (with `--discuss` when `discuss: true`).
Linear with `погнали`: status In Progress. ADO: move the status yourself (in `аккуратно` with an ok). After every
`orch start` and `orch resume`, SendMessage to the session `<repo>-<task-id>` with the task id in lower case (for STS-123 in repo uszko:
`uszko-sts-123`), the same name the executor was started with (`--name`), with `notify_when_idle: true` and no message, to
hear when that executor ends its turn.

A resume after a wait (Stepan's answer, an ok) also needs a free slot; without one it waits for the next slot. A task
Stepan has just discussed and said "поехали" to runs at once, even over the limit. Areas that grew during a
discussion count from the next dispatch; running tasks are not stopped (an overlap ends as a rebase conflict, which
the executor resolves).

## Watching

Keep one CronCreate job every 30 minutes at a minute that is not :00 or :30, prompt
"orchestrator check: orch status and act on the flags". Create it with the first `orch start` when none exists;
delete it when no task is in `working`, `integrating`, `pr-pending` or `waiting-ok`. When a run says it is the last
one before the 30-day expiry, create it again. Cron lives only in this session: after a restart, Start sets it again.

## Events

An executor message, an idle notice, a cron run or Stepan asking "как дела": run
`orch status ~/main/orchestrator/<repo>` and act on every flag.

- `stopped` (working or integrating, and the session ended its turn without a report, failed or was stopped, for
  example by a reboot): read `claude-super logs <session>`. Then `orch resume <task> "Продолжай: <what you saw>"`,
  or, if it is stuck for good, Blocked with the reason and a line for Stepan.
- `vanished` (the session is gone or was never recorded): in `working` or `integrating` run
  `orch resume <task> "Продолжай с того места, где остановился"`; in a waiting phase nothing now, the next
  `orch resume` with the answer or the ok brings the session back. With `session=-` (no session recorded and none
  found by name) the executor was never launched or its record is lost, and `orch resume` cannot help. In `working`
  or `integrating`: check the worktree and run `orch start <task>`. In a waiting phase: keep waiting; once Stepan
  answers, write the answer (or the ok) to the tracker or `questions.md` first, then `orch start <task>` (with
  `--discuss` when the reason was `discuss`); the new executor reads the answer there.
- `blocked` (the session waits on a permission prompt in a working phase): into the report for Stepan. In a waiting
  phase a blocked session is the normal wait for Stepan and has no flag.
- `check-pr` (act only when `session=` in `orch status` is not `working`; while it is working, do nothing): read the
  PR status through the ADO MCP. Completed with `acceptance: before-merge`:
  `orch state <task> done merged=PR-<id>`. Completed with `acceptance: after-merge`:
  `orch resume <task> "PR слит, проведи приёмку"`; the executor writes `done` itself after acceptance. Abandoned, a
  failed policy or a conflict: `orch resume <task> "<what happened to the PR>"`.
- `cleanup` (done, the executor's session has ended its turn, the task does not hold the lock, the worktree is still
  there): check the merge (`merge: push`: the `merged` commit is in `origin/<main_branch>`; `pr`: the PR is
  completed, a squash merge is fine). Then, from the main checkout, `git worktree remove --force <worktree>` (untracked
  build output in a merged worktree is disposable), `git branch -D <branch>`, `claude-super rm <session id>`, where the id is the `session:` field of
  task.md (the short id), never the session name, and give the slot to the next task. Then, if the main checkout is on
  `main_branch` and its tree is clean, `git -C <repo> pull --ff-only`; otherwise leave it and mention it in the
  report. Never remove a worktree without this flag.
- `tracker-pending`: make the tracker write named in `state.json`, then `orch state <task> keep tracker_pending=`.
- Phase `waiting-owner` with `reason=question`: the question goes into the report for Stepan.
- Phase `waiting-owner` with `reason=discuss`: tell Stepan `claude-super attach <session>`.
- Phase `waiting-ok`: ask Stepan about exactly the `action` in `state.json`.
- Phase `failed`: into the report for Stepan with the reason.
- Lock `holder-stopped`:
  `orch resume <holder task> "Ты держал замок, но сессия перезапускалась: начни слияние заново с шага 1"`.
- Lock `holder-dead`: nothing for the lock itself; the next `orch lock acquire` returns 3 and that executor repairs
  the environment. Resume the holder's task if it is not done.
- Lock `stale`: tell Stepan which task holds it and for how long. Never force a working holder.

`orch lock release ~/main/orchestrator/<repo> --force` only when the holder is dead or its session is not working; it
always leaves the lock dirty for the next holder.

## Answers and oks

Stepan answers a question: write the answer to the tracker (Linear comment) or `questions.md`, move Linear from
Blocked to In Progress, then `orch resume <task> "Ответ Степана: <his words>"`. An ok in `аккуратно` goes the same
way and names the one action it covers: `orch resume <task> "Ок на <action>"`. Answers and oks always go through
`orch resume`, so the executor gets them as a prompt and never as a peer message.

## Trackers

- Linear: in `погнали` executors write comments and statuses of their own issues; you create issues and fix drift.
- ADO: only you touch it, only titles and statuses, never agent text: a wall of AI text on the board shows
  colleagues that Stepan does not open his tasks. Everything else stays in the folder.
- `none`: nothing outside the folder.
- Mode `аккуратно`: every tracker write, push, PR, merge and deploy needs Stepan's ok, each time. An old ok never
  covers a new action.

## Report

When Stepan asks, and as the answer to his first question in the morning: what was merged (with the pushed commits
or PRs), decisions and assumptions worth knowing (from the ledgers), what waits for him and why (questions,
discussions with the attach command, oks), who is stuck, what is running. Plain Russian, short, no tables and no
headers, a few short lines per point. Name a task by its key plus a few words, never a bare number. For work projects
keep it short enough to retell at a standup.

## Reset

Nothing important lives only in this conversation. A new session reads `project.md`, the tracker, `orch status` and
the task folders, and continues.
