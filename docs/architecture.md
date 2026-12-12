# Архитектура claudefiles

Тех-диаграммы деплоя: структура модулей, потоки данных, прогон `setup.sh`, разница профилей. Правятся в том же PR, что и код. Лейблы однострочные ради рендера в Linear.

## Компоненты по слоям

Слои по ответственности, стрелки вниз. `common.sh`, утилиты, доступны всем слоям (не рисуем 8 стрелок). Единственное обратное ребро-исключение помечено пунктиром: `_chromium_present`→`config` (deps.sh:58).

```mermaid
flowchart TD
  subgraph orch["Оркестрация"]
    setup["setup.sh"]
    prof["profiles.sh (provision_selected + recipes)"]
    cleanm["clean.sh (ластик чистой установки)"]
  end
  subgraph sysdeps["Системные deps"]
    deps["deps.sh"]
  end
  subgraph appliers["Модули-appliers"]
    settings["settings.sh"]
    jsonmerge["jsonmerge.py (мёрдж settings)"]
    skills["skills.sh"]
    plugins["plugins.sh"]
    mcp["mcp.sh (снятие старых регистраций, linear login)"]
    rules["rules.sh (rules/*.md, снятие блоков CLAUDE.md)"]
    pluginpy["profile_plugin.py (плагин skills/claudefiles)"]
    doctor["doctor.sh (setup.sh --doctor, ничего не пишет)"]
    kb["kb.sh (+ kb_settings.py: записи settings; kb_workspace_unwire: снятие зонтичных симлинков; kb_reviewer_apply: таймеры ревизии)"]
    orchm["orch.sh (обёртка orch, скиллы ролей)"]
  end
  subgraph cfg["Хранилище конфига"]
    config["config.sh"]
    configio["config_io.py (secrets.json)"]
  end
  subgraph util["Утилиты (доступны всем слоям)"]
    common["common.sh: log / warn / die / require_cmd"]
  end

  setup --> prof
  setup --> deps
  setup --> config
  setup --> cleanm
  setup --> mcp
  setup --> doctor
  prof --> settings & skills & plugins & mcp & rules & pluginpy
  prof --> kb
  prof --> orchm
  prof --> cleanm
  settings --> jsonmerge
  kb --> config
  prof --> config
  mcp --> config
  config --> configio
  deps -.->|исключение| config
```

`setup --> mcp` — модуль, вызываемый оркестратором в обход `prof`: фаза `linear auth` зовёт `mcp_linear_login` напрямую (`setup.sh`, после verify), а не через рецепт профиля. Отсюда же `mcp --> config`: `mcp_linear_login` читает `config_flag` и `_has_tty`. `setup --> doctor` — отдельная ветка: `setup.sh --doctor` выходит до фазы config и ничего не меняет; `doctor` рендерит ожидаемые файлы во временный каталог и сравнивает с живыми.

## Потоки данных

Что откуда читается и куда пишется при деплое. Цилиндры - персистентные стора.

```mermaid
flowchart LR
  tmpl["settings/*.template.json"] --> settings["settings.sh"] --> setjson[("settings.json")]
  secrets[("secrets.json")] -->|build_servers.py| pluginpy["profile_plugin.py"] --> plugin[("skills/claudefiles: plugin.json, hooks.json, .mcp.json (600)")]
  rules["rules.sh"] --> rulesfiles[("rules/personal.md, rules/codex-review.md")]
  rules -->|снятие блоков| cmd[("CLAUDE.md")]
  mcp["mcp.sh"] -->|claude mcp remove| oldmcp[("старые MCP-регистрации по managed-mcp.*.json")]
  skills["skills.sh"] --> skdir[("skills/*")]
  prof["profiles.sh"] --> wrap["~/.local/bin/claude-<name>"]
  prof --> creds[(".credentials.json симлинк")]
  kb["kb.sh"] --> vault[("волт: projects/, global/INDEX.md")]
  kb --> rules[("rules/kb.md + rules/kb-index.md")]
  kb -->|kb_settings.py| setjson
  kb --> kbman[("managed-kb.<profile>.json")]
  orchm["orch.sh"] --> orchwrap[("~/.local/bin/orch, runtime/orch-acceptance.md")]
  orchm --> orchskills[("super: skills/orchestrator, skills/executor")]
```

`kb --> setjson` идёт мимо `settings.sh` намеренно: `jsonmerge.py` заменяет управляемый ключ целиком, а под `env` и `permissions` живут записи пользователя, поэтому kb владеет своими записями через манифест, как `mcp.sh` владеет серверами.

## Прогон setup.sh

Один деплой сверху вниз. По фичам deps не фатальны (warn и продолжает). Отсутствие `claude` на preflight тоже только warn: vanilla проходит (снятие старых MCP-регистраций откладывается до следующего прогона), в super плагины не ставятся и проверка superpowers пропускается с warn. Фатально: нет `git`/`python3` (`require_cmd`), `claude` старше 2.1.329 или его версию не удалось прочитать, нет обязательного конфига без TTY; exit 1 при упавших профилях. Каждый вызов `claude` идёт через `cli_run`: `timeout --foreground`, stdin из `/dev/null`, своя граница в секундах (`CLAUDEFILES_CLI_TIMEOUT` переопределяет все). Исключение одно: `claude mcp login` для Linear получает stdin терминала и вызывается через `timeout --foreground` напрямую. Между `provision_selected` и `verify` идут `kb_workspace_unwire` (снимает зонтичные симлинки прежних версий) и `kb_reviewer_apply` (таймеры ревизии только при `kb.reviewer=true` вне контейнера); оба один раз за прогон, их провал даёт `warn`, а не exit. После verify и этого exit 1 — отдельная фаза `linear auth` (только при `flags.linear=true`): `mcp_linear_login` за раз на каждый выбранный профиль, в его собственном `CLAUDE_CONFIG_DIR`; она никогда не роняет прогон, только warn. `setup.sh --doctor` в эту последовательность не входит: он выходит сразу после preflight.

```mermaid
sequenceDiagram
  autonumber
  participant U as setup.sh
  participant C as config
  participant D as deps
  participant P as provision_selected
  participant R as recipe_*
  participant M as модули *_apply
  Note over U: preflight: git/python3 обязательны (die), нет claude = warn, claude < 2.1.329 или версия не читается = die
  Note over U: clean (опционально): подтверждение, preflight, бэкап, снос ответов и манифестов
  U->>C: config_ensure_all (опрос флагов и секретов)
  C-->>U: secrets.json
  U->>D: deps_apply (pacman по флагам)
  opt зависимость недоступна
    D-->>U: warn + ручная команда, continue
  end
  U->>P: provision_selected(vanilla, super)
  loop каждый профиль (субшелл: TARGET, CONFIG_DIR)
    opt чистая установка
      P->>P: clean_profile (снос конфиг-поверхности)
    end
    P->>R: recipe_vanilla / recipe_super
    R->>M: [plugins], plugin, settings, rules, skills, [kb], снятие старых MCP
    M-->>R: skills/claudefiles, settings.json, rules/*.md
    Note over R: старое снимается только после записи плагина
    alt рецепт упал
      R-->>P: fail -> PROVISION_FAILED += профиль
    else успех
      R-->>P: ok (+ creds симлинк, wrapper)
    end
  end
  U->>U: kb_workspace_unwire + kb_reviewer_apply (once, не per-профиль)
  U->>U: verify (json.tool каждого settings.json)
  opt есть упавшие профили
    U-->>U: warn список + exit 1
  end
  opt flags.linear == true (и не было exit 1 выше)
    loop каждый выбранный профиль (субшелл: CONFIG_DIR)
      U->>M: mcp_linear_login(profile)
      M-->>U: warn (дрейф конфига / таймаут проверки / needs-auth без TTY / неопознанный статус) ИЛИ browser-логин (needs-auth + TTY) ИЛИ тихо (Connected) — никогда не роняет прогон
    end
  end
```

## Рецепты: vanilla vs super

Ключевые отличия: vanilla не зовёт `plugins_apply` и self-verify, пишет `rules/personal.md` и снимает старые MCP-регистрации и по манифесту `managed-mcp.vanilla.json`, и по старому `managed-mcp.json` (с `~/.claude.json`). Super ставит плагины до записи `settings.json`, пишет `rules/codex-review.md` и в конце проверяет, что superpowers установлен. Общее: плагин `skills/claudefiles` пишется раньше настроек, а старые хуки и MCP-регистрации снимаются только если он записан (`plugin_ok`). Блоки `CLAUDE.md` от плагина не зависят: блок правила снимается, когда файл правила наш или правило выключено, блок `vision` снимается всегда.

```mermaid
flowchart LR
  subgraph V["recipe_vanilla (~/.claude)"]
    direction TB
    v1["plugin_apply vanilla (hooks.json, .mcp.json)"]
    v2["profile_settings (vanilla tmpl, strip = plugin_ok)"]
    v3["profile_rules: personal.md + снятие блоков"]
    v4["skills_apply (f, f)"]
    v5["kb_apply vanilla (по флагу)"]
    v6["mcp_migrate_legacy (если плагин записан)"]
    v1 --> v2 --> v3 --> v4 --> v5 --> v6
  end
  subgraph S["recipe_super (~/.claude-super)"]
    direction TB
    s1["plugins_apply (dotnet, cpe)"]
    s2["plugin_apply super (+ SessionStart хук)"]
    s3["profile_settings (super tmpl, dotnet, cpe)"]
    s4["profile_rules: codex-review.md по флагу + снятие блоков"]
    s5["skills_apply (dotnet, cr)"]
    s6["kb_apply super (по флагу)"]
    s7["mcp_migrate_legacy (если плагин записан)"]
    s8["self-verify superpowers, только если claude на PATH -> fail if missing"]
    s1 --> s2 --> s3 --> s4 --> s5 --> s6 --> s7 --> s8
  end
```

## Слои коротко

- Оркестрация (`setup.sh`, `profiles.sh`) знает фазы и рецепты; провижн каждого профиля идёт в субшелле с экспортом `CLAUDEFILES_TARGET` и `CLAUDE_CONFIG_DIR` (`provision_selected` в `profiles.sh`).
- Модули-appliers идемпотентны и владеют своим артефактом; `jsonmerge.py`: только логика мёрджа settings (включая снятие старых хуков по точной форме), `config_io.py`: только хранилище секретов, `profile_plugin.py`: только запись плагина профиля.
- Все стора секретов пишутся с `chmod 600` (`config_io.py:42-44`, `.mcp.json` в `profile_plugin.py`).

## Память по идентичности репозитория

`kb_launchers_apply` устанавливает общий `repo_memory.py`, shim настоящего клиента и блок PATH в настройках оболочки, не заменяя npm/native-установку и не требуя dotfiles. `generate_wrapper` направляет `vanilla` и `super` в запускатель. Любой Git remote автоматически выбирает `repositories/<имя>-<хеш>/`; необязательный `<KB>/repositories.json` задаёт aliases и явные привязки. Без сетевого remote используется постоянный ID в Git metadata. `autoMemoryDirectory` передаётся настройками сессии; индекс области подключается независимо от зонтичной папки. Прежняя память checkout копируется при первой инициализации. `CLAUDE_CODE_REMOTE_MEMORY_DIR` остаётся для каталогов вне Git и прямого upstream-запуска. [Подробности и миграция](repository-memory.md). Папки без Git получают дом через `kb_homes.py` (контекст, проект, машина). Ревизия: `kb_review.py` с модулями `kb_vault.py`, `kb_history.py`, `kb_tasks.py`, `kb_apply.py`; запуск таймером или `claudefiles-kb review`.
