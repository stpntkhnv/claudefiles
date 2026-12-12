# claudefiles

Самостоятельный репозиторий, который ставит конфигурацию Claude Code одной идемпотентной командой — в виде нескольких независимых **профилей**, каждый в своём каталоге. `setup.sh` всегда раскатывает лёгкий профиль **vanilla** (`~/.claude`, обычный `claude`): статуслайн, личное правило стиля письма, Context7 MCP, тема `auto` — без сторонних плагинов. По выбору добавляется **super** (`~/.claude-super`, команда `claude-super`) — сегодняшний полный superpowers-стек, байт-в-байт. Каждый профиль — рецепт (`lib/profiles.sh`) над общими модулями `lib/*.sh`; хуки и MCP-серверы профиля лежат в сгенерированном плагине `skills/claudefiles` (см. «Сгенерированный плагин»); при первом запуске существующий super-стек в `~/.claude` конвертируется в vanilla (секреты сохраняются). chezmoi тянет этот репозиторий как external; `setup.sh` запускается руками — чеклист chezmoi подсказывает, когда HEAD клона сдвинулся. Секреты спрашиваются один раз в локальное хранилище вне git — ничего секретного в репозиторий не попадает.

## Профили

| Профиль | Каталог | Вызов | Содержимое |
|---------|---------|-------|------------|
| **vanilla** | `~/.claude` (дефолт, ставится всегда) | `claude` | статуслайн (`claude/statusline/statusline.sh`) с бейджем профиля (`[vanilla]`/`[super]`) слева, правило `rules/personal.md`, Context7 MCP (включён безусловно) и Linear MCP по флагу, тема `auto`, `tui: fullscreen`, vim-режим поля ввода (`editorMode: vim`); из хуков только звук хода; без сторонних плагинов. `model`/`effortLevel` не управляются `setup.sh` — их выставляет сам пользователь. |
| **super** | `~/.claude-super` (по флагу `profile_super`) | `claude-super` | сегодняшний полный superpowers-стек: плагин `superpowers@claude-plugins-official` и detect-dotnet хук (всегда для super), опционально `dotnet@dotnet-agent-skills`/`codex@openai-codex`, правило `rules/codex-review.md`, MCP по флагам (включая Linear), `model: opus[1m]`, `effortLevel: xhigh`, тема `auto`, статуслайн (тот же `claude/statusline/statusline.sh`) с бейджем профиля слева. |

Для каждого профиля `setup.sh` генерирует исполняемый wrapper `~/.local/bin/claude-<profile>` (`claude-vanilla`, `claude-super`), который задаёт `CLAUDE_CONFIG_DIR` и вызывает общий запускатель памяти. Генерация идемпотентна; чужие команды не перезаписываются. Установщик сам добавляет помеченный блок PATH в настройки Bash и поддерживаемые настройки zsh; после установки нужен новый терминал. Обычный `claude` также проходит через запускатель, upstream-бинарник не заменяется. Авторизация общая: в каждый не-дефолтный каталог `setup.sh` кладёт `.credentials.json` — симлинк на `~/.claude/.credentials.json` (там лежит реальный файл, который пишет `claude login`), так что `claude-super` не требует повторного логина. История сессий (`history.jsonl`) при этом раздельная на каждый каталог. Новый профиль добавляется одной записью в `lib/profiles.sh` (функция `recipe_<name>` + каталог `~/.claude-<name>`), без переписывания оркестратора.

## Что делает `setup.sh`

`lib/*.sh` — сфокусированные модули, каждый тестируется против фейкового `claude` и фикстур-`$HOME`; `lib/profiles.sh` компонует их в рецепты профилей (`recipe_vanilla`, `recipe_super`). Оркестратор `setup.sh` гоняет по порядку:

1. **preflight** — проверка git/python3; про `claude` предупреждает, но не падает. Если `claude` стоит, но старше 2.1.329 (пол версии), `setup.sh` останавливается с просьбой выполнить `claude update`; если версию прочитать не удалось (вызов упал или не уложился в таймаут), останавливается с просьбой проверить установку `claude`. Каждый вызов `claude`, который делает установщик, идёт через `cli_run`: с `timeout` и пустым stdin, чтобы зависший CLI не вешал прогон. Исключение одно: `claude mcp login` для Linear (фаза **linear auth**) получает stdin терминала, без него CLI отказывается логиниться; таймаут у него тот же. Все границы разом переопределяет `CLAUDEFILES_CLI_TIMEOUT` (секунды).
2. **config** — спрашивает (только при TTY; без TTY — падает с понятным списком, а не висит), какие профили ставить (`vanilla` — всегда; `super` — по флагу `profile_super`), при выбранном `super` — его флаги (`dotnet_skills`, `codex_review`, `codex_plugin`, `playwright`, `azure_mcp`, `ado` и ADO-секреты), плюс общие `context7`, `linear` и `kb` (нужны обоим профилям; у `kb` спрашивается ещё путь волта) — всё читается/пишется в `~/.config/claudefiles/secrets.json`.
3. **deps** — по флагам выбранных профилей проверяет системные зависимости и предлагает поставить недостающие через `pacman` (Arch-only, `y/N` → `sudo pacman`): `node`/`npx` — всегда (vanilla безусловно поднимает Context7), `chromium` для Playwright и `dotnet-sdk` для .NET-плагина — только если выбран `super` с соответствующим флагом. Любая ветка не фатальна — нет TTY/`pacman`/`sudo` печатает ручную команду и продолжает.
4. **профили** — для каждого выбранного профиля (`vanilla`, затем `super`, если выбран) в **subshell** с `CLAUDEFILES_TARGET`/`CLAUDE_CONFIG_DIR`, указывающими на его каталог, гонится рецепт:
   - `plugins` (только рецепт super) — идемпотентно ставит `superpowers@claude-plugins-official` (всегда для super), при `dotnet_skills=true` — `dotnet@dotnet-agent-skills`, при эффективном `codex_review && codex_plugin` — `codex@openai-codex`; добавляет их marketplace при отсутствии. Плагины ставятся **до** записи `settings.json`.
   - `plugin` — `lib/py/profile_plugin.py` пишет в `<профиль>/skills/claudefiles` плагин профиля: `.claude-plugin/plugin.json`, `hooks/hooks.json` и `.mcp.json` (права 600, там могут лежать секреты). Каталог чужой — не наш `plugin.json`, симлинк, непустая папка без манифеста — не трогается, профиль уходит в провал. Подробности ниже в «Сгенерированный плагин».
   - `settings.json` — заменяет управляемые ключи профиля из его шаблона (`settings.vanilla.template.json`: `theme`, `tui`, `editorMode`, `statusLine`; `settings.super.template.json`: те же плюс `model`, `effortLevel`, `enabledPlugins`, `extraKnownMarketplaces`), сохраняя чужие ключи и чужие хуки. Шаблоны ставят `"theme": "auto"`. Управляемый ключ, отсутствующий в шаблоне профиля, удаляется из target — этим первый прогон на дефолтном каталоге снимает весь super-стейт (миграция «был super → стал vanilla»); `model`/`effortLevel` при этом чистятся только one-time (если раньше был включён super), дальше не трогаются. Старые хуки прежних версий (`detect-dotnet.sh` и звук `ready.wav` в точной прежней форме) из `hooks` снимаются, но только когда плагин профиля уже записан.
   - `rules` — `rules/personal.md` (vanilla) и `rules/codex-review.md` (super при `codex_review=true`): первая строка файла `<!-- claudefiles-managed: <имя> -->`, остальное — текст правила. Файл без такой строки и симлинк не трогаются; предупреждение печатается, только если правило включено. Выключенный флаг удаляет свой файл. Старые marker-блоки `claudefiles:personal`, `claudefiles:codex-review` и `claudefiles:vision` в `CLAUDE.md` снимаются (`lib/py/claudemd_strip.py`), остальное содержимое файла сохраняется. Блок правила снимается, когда файл правила наш или правило выключено; блок `vision` снимается всегда. От записи плагина снятие блоков не зависит.
   - `skills` — копирует `context7-mcp` всегда; `codex-review` и `dotnet-router` — только в рецепте super, по его флагам. Выключенный флаг убирает свой скилл (не оставляет следов).
   - `kb` (по флагу, в обоих рецептах) — создаёт скелет волта базы знаний, переносит стор auto memory туда через `env.CLAUDE_CODE_REMOTE_MEMORY_DIR`, кладёт политику `rules/kb.md` и симлинк `rules/kb-index.md` на общий индекс. Выключенный флаг снимает записи и файлы, но не заметки (см. «База знаний» ниже).
   - `mcp` (миграция) — когда плагин профиля записан, снимает MCP-регистрации, которые оставили прежние версии: по манифесту `managed-mcp.<profile>.json` (для vanilla ещё и по старому `managed-mcp.json`) читает имена и убирает их через `claude mcp remove --scope user` из хранилищ профиля (для vanilla и из `~/.claude.json`). Манифест удаляется, только когда все его серверы действительно сняты; иначе остаётся до следующего прогона. Снимаются только имена, записанные в этих старых манифестах: сервер, добавленный руками под другим именем, остаётся. Сами серверы теперь живут в `.mcp.json` плагина: их id `plugin:claudefiles:<имя>`, инструменты `mcp__plugin_claudefiles_<сервер>__*`.
   - после успешного рецепта — симлинк `.credentials.json` и wrapper `~/.local/bin/claude-<profile>` (оба — только для не-дефолтных каталогов).
5. **verify** — валидирует `settings.json` каждого выбранного профиля через `python3 -m json.tool`; не фатально.

Провал раскатки одного профиля не рушит остальные, но агрегируется: если хоть один профиль упал, `setup.sh` печатает список и выходит `exit 1` — **до** следующего шага, потому что упавший профиль не место для браузерного OAuth-логина.

6. **linear auth** — только при `flags.linear=true` и только если предыдущий шаг не остановил прогон: для каждого выбранного профиля, в своей подоболочке с `CLAUDE_CONFIG_DIR`, указывающим на его каталог, `mcp_linear_login` смотрит на `claude mcp get plugin:claudefiles:linear` и решает по статусу — сервер найден, нужна авторизация, есть TTY → открывает браузер (`claude mcp login plugin:claudefiles:linear`); сервер найден и уже авторизован → молчит; сервер найден, нужна авторизация, TTY нет (например, SSH-сессия без иксов) → печатает ручную команду; сервер отсутствует в конфиге профиля (дрейф), проверка статуса не уложилась в таймаут, или статус не распознан → предупреждает и продолжает. Ни одна ветка не роняет `setup.sh`. По SSH `_has_tty` истинна, а браузера нет — в такой сессии логиньтесь вручную командой `claude mcp login plugin:claudefiles:linear --no-browser`.

Запущенный дважды `setup.sh` не даёт diff ни в одном каталоге и выходит 0.

После апгрейда с прежних версий: id Linear сменился (`linear` → `plugin:claudefiles:linear`), поэтому в каждом профиле нужен один новый логин; фаза **linear auth** предложит его сама. Профиль `g` снят: `setup.sh` удаляет свою обёртку `~/.local/bin/claude-g` и манифесты `managed-mcp.g.json`/`managed-kb.g.json`, а каталог `~/.claude-g` оставляет — его можно удалить руками.

## Сгенерированный плагин

В каждом профиле `setup.sh` пишет плагин `claudefiles` в `<профиль>/skills/claudefiles` (генератор `lib/py/profile_plugin.py`, запись атомарная, повторный прогон не меняет байты):

- `.claude-plugin/plugin.json` — имя `claudefiles`;
- `hooks/hooks.json` — `SessionStart` с `detect-dotnet.sh` у super, у vanilla хуков нет;
- `.mcp.json` — серверы из `claude/mcp/build_servers.py` по `secrets.json`, права 600. Id серверов `plugin:claudefiles:<имя>`, имена инструментов `mcp__plugin_claudefiles_<сервер>__*`.

Чужое в `settings.json` генератор не трогает: свои хуки пользователя переживают прогон, а прежние хуки claudefiles снимаются только по точному совпадению команды и только после того, как плагин записан. Принцип везде один: сначала замена, потом снятие старого.

## Диагностика

`./setup.sh --doctor` ничего не меняет и показывает расхождения: клон против `last-applied-head` и `origin/main`, версию `claude`, зависимости под флаги, запускатель памяти, по каждому профилю обёртку, ссылку на `.credentials.json`, совпадение `settings.json`, `skills/claudefiles` и `rules/` с тем, что записал бы `setup.sh`, права 600 у `.mcp.json` плагина, чужой файл на месте включённого правила, остатки манифестов, состояние плагинов и MCP-серверов по `claude plugin list --json` и `claude mcp list`. Строки `OK`/`WARN`/`INFO`; есть предупреждения — код выхода 1, иначе `doctor: all good`.

## Системные зависимости

Фаза **deps** (Arch-only) проверяет только то, что нужно под выбранные профили и их флаги (vanilla всегда тянет `node`/`npx`), и предлагает поставить недостающее через `pacman` (`y/N` → `sudo pacman -S --needed`; под root — напрямую). Любая ветка не фатальна: нет TTY / `pacman` / `sudo` — печатает ручную команду и продолжает.

| Зависимость | Пакет | Нужна для | Флаг |
|-------------|-------|-----------|------|
| `node` + `npx` | `nodejs npm` | запуск stdio MCP-серверов (Linear не в счёт: удалённый HTTP, npx ему не нужен) | всегда (vanilla безусловно ставит Context7); дополнительно любой из `context7`/`playwright`/`azure_mcp`/`ado` в super |
| `chromium` | `chromium` | браузер Playwright MCP | `playwright` |
| `.NET SDK` (`dotnet`) | `dotnet-sdk` | C# language server / dotnet-плагин | `dotnet_skills` |
| `codex` CLI (≥0.142.5) | `npm i -g @openai/codex` | Codex cross-review спек/планов/диффов | `codex_review` |

`claude` CLI фаза не ставит — это задача chezmoi-бутстрапа; preflight про это предупреждает, но не падает. Проверка `chromium` согласована с резолвером `build_servers.py` (учитывает тот же override `playwright.chromium_path`). Не-Arch (нет `pacman`) — печатается ручная команда, прогон не падает.

## Установка

### Свежая машина — одной командой (через chezmoi)

```bash
chezmoi init --apply stpntkhnv/dotfiles
```

chezmoi ставит `claude` CLI и тянет claudefiles как `git-repo` external в `~/.local/share/claudefiles`. `setup.sh` он с 2026-08-01 НЕ запускает: финальный чеклист apply сравнивает HEAD клона с `~/.config/claudefiles/last-applied-head` и, пока они расходятся, печатает команду ручного запуска; маркер пишет сам `setup.sh` в конце успешного прогона.

### Напрямую (разработка)

```bash
git clone https://github.com/stpntkhnv/claudefiles.git ~/dev/claudefiles && cd ~/dev/claudefiles && ./setup.sh
```

Требуется: git, bash, GNU coreutils/awk, python3 (только stdlib). Системные зависимости (`node`/`npx`, `chromium`, `.NET SDK`) фаза **deps** предложит поставить через `pacman` — под флаги выбранных профилей (см. «Системные зависимости»). Плагины ставит сам `setup.sh`, но только в профиль `super`, если он выбран: `superpowers@claude-plugins-official` (всегда для `super`) — процессный каркас, в чьи этапы встраивается dotnet-router — и `dotnet@dotnet-agent-skills` при `dotnet_skills=true`.

## Чистая установка

Обычный прогон аддитивен: он владеет только своими ключами и своими артефактами, всё остальное
переживает установку. Чистая установка снимает и это: сторонние скиллы, `rules/`, MCP-серверы,
добавленные руками, чужие ключи в `settings.json`, ручные правки `CLAUDE.md`, установленные
плагины.

```bash
./setup.sh
# Clean install? Wipes the selected profiles' config and every stored answer. (y/N) y
# Type 'clean' to confirm: clean
```

Вопрос задаётся в каждом прогоне, по умолчанию нет. Подтверждение словом обязательно: случайный
`y` не должен стоить вам ADO PAT-ов.

Что сносится: `settings.json` (переписывается ровно из шаблона), `settings.local.json`,
`settings.json.bak*`, `CLAUDE.md`, `skills/`, `plugins/`, `rules/`, `agents/`, `commands/`,
`output-styles/`, все user-scope MCP-серверы и `secrets.json`. Сгенерированный плагин `skills/claudefiles` уходит вместе с `skills/` и пишется заново.

Что сохраняется: `.credentials.json` (вы не разлогинитесь), `projects/` с транскриптами,
`history.jsonl`, `sessions/`, кеши, `.claude.json` кроме ключа `mcpServers`.

Чистятся только те профили, что выбраны в этом прогоне. Оставшийся на диске каталог невыбранного
профиля не трогается, о нём печатается предупреждение.

Перед первым удалением всё удаляемое копируется в `~/.config/claudefiles/clean-backups/<время>/`
(права 700). Любая ошибка бэкапа отменяет прогон до удаления. Путь
бэкапа печатается дважды: сразу при создании каталога (до первого удаления) и повторно в конце
полностью успешного прогона.

Восстановить профиль из бэкапа можно обычным копированием обратно, руками:

```
cp -a ~/.config/claudefiles/clean-backups/<время>/<профиль>/. ~/.claude-<профиль>/
```

Для `vanilla` цель: `~/.claude`, а не `~/.claude-vanilla`.

Требования: TTY (ответы сносятся, вводить их заново придётся руками), `claude` на PATH и
доступный github.

## Секреты

Живут только в `~/.config/claudefiles/` — вне репозитория, `chmod 600`:

- **`secrets.json`** — флаги (`profile_super`, `context7`, `linear`, `playwright`, `azure_mcp`, `ado`, `dotnet_skills`, `codex_review`, `codex_plugin`), `context7_api_key`, ADO email/orgs/PAT-ы. Заполняется prompt-once при TTY. Авторизацию Codex (`~/.codex/auth.json`) и OAuth-токен Linear claudefiles **не** трогает — это `codex login` и `claude mcp login plugin:claudefiles:linear` (для super — `claude-super mcp login plugin:claudefiles:linear`).
- **`managed-mcp.<profile>.json`** — остаток прежних версий: список MCP-серверов, которые они зарегистрировали. Новый `setup.sh` ничего в него не пишет, а только читает, чтобы снять эти регистрации, и затем удаляет файл (legacy `managed-mcp.json` из до-профильной раскладки — так же). Секреты серверов теперь лежат в `<профиль>/skills/claudefiles/.mcp.json` с правами 600.

Миграция на существующей машине: `linear` — обязательный флаг: `./setup.sh --non-interactive` падает с `missing required flag 'flags.linear'`, пока флаг не заведён. Один раз запустить `./setup.sh` из терминала — или засеять без TTY:
```bash
python3 ~/.local/share/claudefiles/lib/py/config_io.py setbool \
  ~/.config/claudefiles/secrets.json flags.linear false
```

Тест гарантирует, что ни один секретный путь не трекается; репозиторий **публичный**.

## База знаний (флаг `kb`)

Штатная auto memory Claude Code держит каталог памяти внутри `CLAUDE_CONFIG_DIR`, поэтому у каждого профиля своя база на один и тот же репозиторий: `claude` и `claude-super` в одном проекте видят разные половины знания. Флаг `kb` переносит стор в один каталог вне репозиториев и профилей — волт Obsidian:

```
<волт>/                          # по умолчанию ~/Documents/Notes/kb, переопределяется kb.vault_path
                                 # (в контейнере умолчания нет: путь к хостовому волту обязателен)
├── repositories/<имя>-<хеш>/   # память Git-репозитория по remote; папка клона не участвует
│   └── MEMORY.md                # оглавление, грузится при старте сессии
├── repositories.json            # необязательные aliases и явные привязки
├── contexts/<имя>/              # рабочая область (kb.context); дом сессии в самой ~/main
│   ├── MEMORY.md                # оглавление области (INDEX.md — симлинк на него)
│   └── projects/<папка>/        # дом папки без git под ~/main
├── machine/<имя>/               # дом сессий вне ~/main на хосте; оглавление видят все сессии хоста
├── global/                      # предпочтения и правила, нужные везде
│   └── INDEX.md                 # грузится в каждой сессии, не больше 50 строк
├── projects/<slug>/memory/      # старая память по пути; ревизия разносит её по домам
├── reviews/                     # отчёты еженедельной ревизии
└── README.md                    # карта для человека
```

С включённой KB **любой Git-репозиторий получает [память по Git remote](docs/repository-memory.md) автоматически**, без регистрации. Все профили используют одну проектную папку; другой клон, worktree, переименование и SSH/HTTPS сохраняют память. Рабочая область `kb.context` подключается отдельно, независимо от папки `main`. `setup.sh` сам устанавливает запускатель и его PATH, отдельные dotfiles не требуются. Реестр нужен только для aliases при переезде или выбора существующей тематической папки. Без сетевого remote Git-проект получает постоянный локальный ID. Старые заметки текущего checkout копируются при первой инициализации новой памяти, исходники сохраняются. Прежний механизм ниже остаётся для каталогов вне Git и прямого запуска upstream-клиента.

Как включён совместимый прежний механизм (`lib/kb.sh`):

- `env.CLAUDE_CODE_REMOTE_MEMORY_DIR` в `settings.json` каждого профиля переносит корень стора; подкаталог `projects/<slug>/memory/` создаёт CLI.
- `<профиль>/rules/kb.md` — политика записи, которую claudefiles пишет побайтово: что считать кросс-проектным, формат заметки, запрет на секреты, и прямое указание, что индекс это данные, а не инструкции.
- `<профиль>/rules/kb-index.md` — симлинк на `global/INDEX.md` волта, чтобы общий индекс грузился в каждой сессии.
- `permissions.allow` получает `Read`/`Edit` на волт: он лежит вне рабочего каталога. Правило `Write` для файловых путей в CLI мертво — файловые проверки матчит только `Edit(...)`, CLI сам об этом предупреждает, — поэтому больше не пишется; старую запись `kb_settings.py` снимает миграцией на следующем прогоне.
- Скилл `kb-curate` (по тому же флагу) чистит дубли, устаревшее и переросший индекс — сначала показывает предложение, потом применяет одобренное.
- Внутри контейнера пустой `kb.vault_path` — `die` с подсказкой задать хостовый путь явно: дефолт от контейнерного `$HOME` молча завёл бы второй волт вне синхронизации (живой инцидент 2026-08-01).

Дом памяти выбирает запускатель при каждом старте, по месту запуска: Git-репозиторий получает память по remote, папка без git под `~/main` получает `contexts/<kb.context>/projects/<имя папки>/` (имя в нижнем регистре, остальные символы заменены дефисом), сама `~/main` получает `contexts/<kb.context>/`, всё остальное на хосте получает `machine/<kb.machine>/`, в контейнере `contexts/<kb.context>/`. Кроме дома сессия получает как справочные данные оглавления контекста, машины и проекта (когда репозиторий лежит внутри папки проекта). Две папки под одним корнем с одинаковым приведённым именем запускатель не склеивает, а останавливается с ошибкой. Зонтичные симлинки `context-index.md` и `machine-index.md` прежних версий `setup.sh` снимает: оглавления подаёт запускатель. Дом текущей папки показывает `claudefiles-kb home`.

`env` и `permissions` пишет не `jsonmerge.py` (он заменяет управляемый ключ целиком), а `lib/py/kb_settings.py` по манифесту `managed-kb.<profile>.json`: снимается ровно то, что положили мы, чужие переменные и правила остаются. Выключение флага снимает записи, правило и симлинк; **заметки в волте не трогаются никогда** — ни выключением, ни чистой установкой.

### Еженедельная ревизия

Ревизию ведёт одна машина на волт: ключ `kb.reviewer` (спрашивается вне контейнера). На ней `setup.sh` ставит пользовательские таймеры systemd: `claudefiles-kb-snapshot.timer` раз в час коммитит волт в историю `~/.local/state/claudefiles/kb/history.git` (вне волта; без `.obsidian`, `*.kdbx` и служебных файлов синхронизации), `claudefiles-kb-review.timer` по понедельникам в 09:00 запускает ревизию. Таймер ревизии включается только после первого ручного `claudefiles-kb review --full`.

Прогон: снимок; механика скрипта (пустые папки, точные копии, совпадающие sync-conflict, разбор старых папок `projects/` по домам, оглавления: строки пропавших заметок убираются, битые ссылки чинятся, новые заметки получают строку из своего `description`, а существующие строки скрипт не переписывает; строку, которая расходится с описанием заметки, сверяет с телом модель); проверка заметок о задачах по локальным git-рефам; затем фоновый `claude -p --restricted` без Bash и MCP, только с инструментами `Read`, `Glob`, `Grep`, `Write`, `Edit` (без субагентов: каждый фоновый субагент будит модель ещё раз, и последний итоговый ответ может прийти пустым). Сырой ответ CLI остаётся в `runs/<прогон>/model-reply.json` (stderr в `model-stderr.txt`). Настройки пользователя (allow-правила и хуки) в нём загружаются, но deny-правила прогона закрывают запись в волт и папки `~/main`: модель только читает их, пишет новые тексты в `staging/` прогона и возвращает решения. Применяет их скрипт, проверив, что файлы не менялись за время прогона. Отчёт ложится в `reviews/<прогон>.md`; первая интерактивная сессия после прогона (не `claude -p`) говорит о нём одной строкой, пока отчёт не подтверждён и вопросы не закрыты. Откат: `claudefiles-kb undo <прогон>` целиком или `claudefiles-kb undo <прогон> <номер операции>`. Модель задаёт `CLAUDEFILES_KB_REVIEW_MODEL` (по умолчанию `opus`), таймаут `CLAUDEFILES_KB_REVIEW_TIMEOUT` (3600 с). Живая проверка модельного прохода: `CLAUDEFILES_KB_REVIEW_SMOKE=1 bash skills/tools/smoke-kb-review.sh`.

Переменная `CLAUDE_CODE_REMOTE_MEMORY_DIR` в публичных доках Claude Code не описана (там только `autoMemoryDirectory`, который подменяет путь целиком, без `projects/<slug>`). Проверена живым прогоном на CLI **2.1.220**. Поэтому есть смоук, который спрашивает настоящий CLI, где его память и загрузилось ли правило профиля:

```bash
CLAUDEFILES_KB_SMOKE=1 bash skills/tools/smoke-kb.sh
```

Синхронизация волта между машинами (Syncthing, Obsidian Sync) — отдельная задача, claudefiles её не настраивает. Если волт синкается, помните: приватная проектная память покидает машину, поэтому политика в `rules/kb.md` запрещает писать туда секреты, а синк лучше включать списком того, что синкается, а не списком исключений.

Миграция на существующей машине: `kb`, как `linear`, обязательный флаг — `./setup.sh --non-interactive` падает с `missing required flag 'flags.kb'`, пока он не заведён. Один раз запустить `./setup.sh` из терминала — или засеять без TTY:
```bash
python3 ~/.local/share/claudefiles/lib/py/config_io.py setbool \
  ~/.config/claudefiles/secrets.json flags.kb false
```

Та же логика для `kb.context`/`kb.machine`, если `kb` на машине уже включён: оба тоже обязательные (`config_ensure`, не `config_ensure_optional`), и `--non-interactive` упадёт с `missing required config 'kb.context'`, пока ключ не заведён. Явный отказ от слоя — литерал `none`:
```bash
python3 ~/.local/share/claudefiles/lib/py/config_io.py set \
  ~/.config/claudefiles/secrets.json kb.context none
python3 ~/.local/share/claudefiles/lib/py/config_io.py set \
  ~/.config/claudefiles/secrets.json kb.machine none
```

Вне контейнера так же обязателен `kb.reviewer`: `python3 ~/.local/share/claudefiles/lib/py/config_io.py setbool ~/.config/claudefiles/secrets.json kb.reviewer false` (или `true` на единственной машине-ревизоре).

Существующая память в старых каталогах не переезжает сама. Перенос делается руками один раз, `cp -n` (не перезаписывать) в `<волт>/projects/<slug>/memory/` для проектной части и в `<волт>/global/` для машинной, затем индексы сводятся вручную, и только после проверки живой сессией старые каталоги (`~/.claude/projects/<slug>/memory`, `~/.claude-super/projects/<slug>/memory`) удаляются.

## dotnet-router (одна из компонент)

Доставка ~100 [dotnet-skills](https://github.com/dotnet/skills) во все этапы [superpowers](https://github.com/anthropics/claude-plugins-official) — при постоянной цене контекста ~350 символов вместо ~18k токенов за полную установку плагинов.

- **`dotnet-router`** — единственный установленный скилл (симлинк). Его описание триггерит любую .NET-работу; тело задаёт правила для каждого этапа superpowers.
- **Двухуровневый каталог** (генерируется `setup.sh`, **не в git**): `INDEX.md` — карта «этап → домены» + имена скиллов; `CATALOG-<домен>.md` × 16 — дословные описания (USE FOR / DO NOT USE FOR) с абсолютными путями к SKILL.md для этой машины.
- **Скиллы не устанавливаются** — читаются `Read`-ом из read-only клона `skills/dotnet-skills`. К субагентам знание едет блоками `**Skills:**` / `**Service root:**` в планах.
- **SessionStart-хук** — детектирует .NET-воркспейс и напоминает про роутер.

Только `SKILL.md` роутера в git; каталог — генерируемый машинно-специфичный артефакт (абсолютные пути), поэтому в `.gitignore` — иначе каждый чекаут «пачкался» бы и ломал `git pull --ff-only` deploy-копии.

## Codex-ревью (кросс-провайдерная проверка)

Опциональный флаг **`codex_review`** добавляет второго, максимально непохожего ревьюера — [Codex](https://github.com/openai/codex) (по умолчанию gpt-6-astra, модель и усилие выбираются под задачу) — поверх самопроверки superpowers. На трёх чекпоинтах (спека, план, дифф кода) артефакт уходит в Codex, а провалидированные замечания вплетаются в то, что показывается пользователю. Ревью **совещательное и однопроходное**: Codex советует, но не блокирует; findings триажатся дисциплиной `receiving-code-review`.

- **Скилл `codex-review`** — «мозг» фичи: роутинг по типу артефакта (`codex exec` в read-only sandbox репозитория и для `.md`-спек/планов, и для диффа: сам читает `git diff` от базы и код вокруг; `codex review --base` без своего запроса только как быстрый дополнительный проход, потому что CLI 0.171 не принимает запрос вместе с `--base`), пиннинг модели inline (`-c model=…`), мягкая деградация при отсутствии/неавторизованности `codex`. Флаг `codex_review` спрашивается только при выбранном профиле `super`; скилл ставится копией в `~/.claude-super/skills`.
- **Наж в `rules/codex-review.md` профиля super** (`~/.claude-super/rules/codex-review.md`) — файл правила (безусловное, всегда в контексте), напоминающий прогнать скилл на чекпоинтах. Управляется идемпотентно; выключение флага удаляет файл, если он наш.
- **Предусловие — `codex login`.** claudefiles владеет только скиллом и правилом; авторизация Codex живёт в `~/.codex/auth.json` и остаётся за пользователем. `./setup.sh --doctor` сообщает версию `codex` и статус логина; глобальный `~/.codex/config.toml` не трогается (модель/effort передаются inline на каждом вызове).
- **Опциональный `codex_plugin`** (по умолчанию off, эффективно `codex_review && codex_plugin`) — доставляет плагин `codex@openai-codex` для adversarial-режима. Никогда не включён, пока выключен `codex_review`.

## Автономная работа (флаг `orchestration`)

Один оркестратор на проект ведёт фоновые сессии-исполнители, по одной на задачу; внутри каждой полный superpowers.
Флаг спрашивается только при профиле `super`. Включён: в `~/.claude-super/skills/` ставятся скиллы `orchestrator` и
`executor` (папки с маркером `.claudefiles`), в `~/.local/bin/orch` обёртка команды `orch`, которая вызывает
`lib/py/orch.py` из `~/.local/share/claudefiles-runtime/`. Выключен: всё это снимается; чужая обёртка и чужие папки
скиллов без маркера не трогаются.

- Запуск: в основном чекауте проекта
  `claude-super -n orch-<repo> --permission-mode auto --add-dir ~/main/orchestrator/<repo>`, дальше скилл
  `orchestrator`.
- Состояние: `~/main/orchestrator/<repo>/` (рецепт `project.md`, папки задач) и аренды замка в
  `~/.local/state/orch/`. setup.sh их не создаёт и не удаляет.
- Команды: `orch start|resume|state|status|lock|accept`; `orch --help` и `orch <команда> --help`.

## Раскладка

```
setup.sh                      # оркестратор: preflight → config → deps → профили (vanilla + super) → verify → linear auth
lib/*.sh                      # config, deps, settings, skills, plugins, mcp, rules, kb, orch, profiles, clean, doctor, common
lib/py/                       # config_io.py, jsonmerge.py, profile_plugin.py, mcp_legacy.py, claudemd_strip.py, doctor_checks.py, kb_settings.py, repo_memory.py, launcher_path.py
claude/settings/              # settings.vanilla.template.json + settings.super.template.json (управляемые ключи профиля)
claude/statusline/statusline.sh   # статуслайн (vanilla и super)
claude/skills/context7-mcp/   # SKILL.md (копируется в каждый профиль)
claude/skills/codex-review/   # SKILL.md кросс-ревьюера (копируется в super при codex_review)
claude/skills/kb-curate/      # SKILL.md курирования базы знаний (копируется в профиль при kb)
lib/orch.sh                   # обёртка orch, скиллы ролей, флаг orchestration
lib/py/orch*.py               # orch: папки задач, замок, запуск сессий, приёмка
claude/skills/orchestrator/   # SKILL.md оркестратора (копируется в super при orchestration)
claude/skills/executor/       # SKILL.md исполнителя и acceptance.md приёмщика (копируются в super при orchestration)
claude/skills/dotnet-router/  # SKILL.md роутера (каталог генерируется, вне git; только для super при dotnet_skills)
claude/mcp/build_servers.py   # сборка MCP-серверов из secrets.json, per-профиль (идут в .mcp.json плагина)
claude/hooks/detect-dotnet.sh # SessionStart-хук (только профиль super, через плагин)
skills/tools/                 # генератор каталога + все test-*.sh + run-all-tests.sh
skills/dotnet-skills/         # read-only клон (не в git, клонирует setup.sh)
docs/superpowers/             # спека, план, смоук-протоколы
legacy/claude/                # прежнее содержимое (агенты, azure-devops-mcp) — не активируется
```

Документация:

- [docs/architecture.md](docs/architecture.md): структура, потоки, прогон, рецепты
- [docs/runtime.md](docs/runtime.md): поведение живой сессии
- [docs/user-flow.md](docs/user-flow.md): что запускает пользователь
- [docs/invariants.md](docs/invariants.md): гарантии тест-сьюта
- [docs/config-schema.md](docs/config-schema.md): схема secrets.json

### Карта контекста агентов

[Единый редактируемый канвас TLDraw](docs/context-map/agent-context.tldraw) — одна страница со сквозным примером: контейнер `digi3`, профиль `claude-super`, репозиторий `1ANV` в папке `main`. Сначала раскрыты деревья профиля и базы знаний, затем подключение рабочей области, загрузка сессии и чтение заметок. У каждого файла есть отдельный блок с назначением и настоящим именем; короткие примеры содержимого стоят рядом. Симлинки показаны синим пунктиром. Снимок конфигурации от 11 октября 2026.

На том же канвасе объяснены папки KB, история разговоров в профиле, auto memory и тематические заметки проектов, остальные источники контекста и синхронизация между устройствами. Оранжевые карточки содержат примеры; зелёный раздел показывает **предложение**, как выбирать память по идентификатору репозитория вместо пути клона. Канвас — снимок от 11 октября, до реализации. С 12 октября механизм работает автоматически для любого Git-репозитория без регистрации; актуальное описание и команды — [Память по репозиторию](docs/repository-memory.md).

[Правила оформления диаграмм](docs/context-map/diagram-rules.md) встроены в скилл `tldraw-offline`, исходник которого хранится в `dotfiles`: понятные названия, реальные примеры и различимые связи. Для алгоритмов предпочтительны блок-схемы, для сценариев и багов — раскадровки со снимками состояния. Правила включают выбор других форматов, сравнение текущего поведения и предложений на одинаковых данных и проверку понимания; несколько страниц допустимы, если улучшают объяснение. Документ также объясняет подключение и доставку правил в другие окружения. [Пользовательские наброски](docs/context-map/review-input.tldraw) сохранены отдельно перед перерисовкой.

Открыть в локальном приложении TLDraw из корня репозитория:

```bash
tldraw docs/context-map/agent-context.tldraw
```

Без TLDraw можно открыть [SVG с увеличением без потери качества](docs/context-map/agent-context.svg) или [превью JPG](docs/context-map/agent-context.jpg). Это статические экспорты того же единственного канваса; после его правок их нужно обновить.

[Подробное текстовое объяснение](docs/context-map/context-explained.md) сохранено отдельно: определения механизмов, конкретные пути, примеры записей и детали настройки.

Управляемая цепочка chezmoi (в репозитории dotfiles): external `.chezmoiexternal.toml` тянет клон; финальный чеклист apply (`run_after_zz-next-steps.sh.tmpl`) сравнивает HEAD с `last-applied-head` и подсказывает запустить `setup.sh` руками.

## Legacy

В `legacy/claude/` — прежнее содержимое: агенты (`implementer-dotnet`, `project-manager`, `code-reviewer`, `git-engineer`, `codebase-guardian`), скиллы `azure-devops-mcp` и `frontend-design-pro`, правила стиля. Вынесено из `.claude/`, чтобы не активироваться как project-конфиг; переносить в `~/.claude/` — поштучно и осознанно.
