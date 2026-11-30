# Runtime claudefiles

Что работает в живой сессии `claude`/`claude-super`. Явно разделено общее и профиль-only: ваниль не такая пустая, как кажется (звук хода есть у обоих профилей). Хуки и MCP-серверы приходят из плагина `claudefiles`, который `setup.sh` пишет в `<профиль>/skills/claudefiles`.

```mermaid
flowchart TD
  subgraph shared["Общее для обоих профилей"]
    sl["statusline.sh (бейдж по arg / CLAUDE_CONFIG_DIR)"]
    snd["плагин claudefiles: Stop и Notification -> paplay ready.wav"]
  end
  subgraph vanillaonly["Только vanilla"]
    vmcp["MCP из плагина: context7 безусловно + linear по флагу"]
    vrule["rules/personal.md"]
  end
  subgraph superonly["Только super"]
    hook["плагин claudefiles: SessionStart detect-dotnet.sh (.NET nudge)"]
    plug["плагины: superpowers, dotnet, codex"]
    smcp["MCP из плагина по флагам: context7, playwright, azure, ADO, linear"]
    srule["rules/codex-review.md (по флагу)"]
  end
  van["claude -> vanilla"] --> shared
  van --> vanillaonly
  sup["claude-super -> super"] --> shared
  sup --> superonly
```

- **statusline** (statusline.sh): бейдж профиля из аргумента настроек или из `CLAUDE_CONFIG_DIR`; cyan=vanilla, magenta=super, yellow=прочее.
- **звук** (плагин, `hooks/hooks.json`; `paplay` на Stop и Notification, оба профиля): `ready.wav`.
- **SessionStart** (только super, тоже из плагина): `detect-dotnet.sh` ищет .NET в дереве и подсказывает `dotnet-router`.
- **MCP**: серверы описаны в `.mcp.json` плагина, id `plugin:claudefiles:<имя>`, инструменты `mcp__plugin_claudefiles_<сервер>__*`. vanilla всегда получает context7 и, по флагу `linear`, Linear (ветка `if profile == "vanilla"` в `build_servers.py`); super — флаг-гейтед набор, куда context7 входит тоже по флагу. Linear единственный не-stdio сервер: удалённый HTTP плюс разовый `claude mcp login plugin:claudefiles:linear`, который `setup.sh` предлагает сам.
- **правила**: `rules/personal.md` и `rules/codex-review.md` читаются каждой сессией как безусловные правила профиля; первая строка файла `<!-- claudefiles-managed: <имя> -->` отмечает, что файл наш.

## Выбор памяти при запуске

Общий запускатель автоматически вычисляет папку по Git remote для любого репозитория и передаёт `autoMemoryDirectory` без регистрации. Профиль и `kb.context` не меняют эту идентичность; оглавление области передаётся отдельно как справочные данные. Переименование папки, новый клон, worktree и SSH/HTTPS сохраняют память. Необязательный реестр задаёт aliases и явные папки; Git без сетевого remote получает постоянный локальный ID. `setup.sh` устанавливает и запускатель, и shell PATH самостоятельно. [Механизм и команды](repository-memory.md). Папки без Git получают дом по месту (`~/main`, папка проекта под ней, машина); оглавления контекста, машины и проекта приходят справочными данными. Пока есть неподтверждённый отчёт ревизии или открытые вопросы, первый ответ сессии сообщает об этом одной строкой.
