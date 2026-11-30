# User-flow claudefiles

Что пользователь запускает и что происходит: bootstrap через chezmoi против прямого прогона, опрос фич, провижн профилей.

Лейблы однострочные ради рендера в Linear.

```mermaid
flowchart TD
  start([Пользователь]) --> how{"Как запускает?"}
  how -->|"новая машина"| chez["chezmoi init --apply (ставит claude, тянет репо)"]
  how -->|"разработка"| direct["./setup.sh"]

  chez --> gate{"HEAD клона != last-applied-head?"}
  gate -->|нет| skip["ничего не делать"]
  gate -->|да| hint["чеклист просит запустить setup.sh руками"]
  hint --> run
  direct --> run["setup.sh"]
  direct --> doc["setup.sh --doctor: только отчёт, ничего не меняет"]

  run --> clean{"чистая установка? (y/N + слово clean)"}
  clean -->|да| wipe["clean-preflight, бэкап, снос secrets.json"]
  clean -->|нет| q{"super профиль?"}
  wipe --> q
  q -->|нет| onlyv["только vanilla"]
  q -->|да| feats["опрос super-фич: dotnet, codex, playwright, azure, ADO"]
  onlyv --> c7{"context7?"}
  feats --> c7
  c7 --> lin{"linear?"}
  lin --> persist[("ответы в secrets.json, повтор не переспрашивает")]

  persist --> deps["deps: pacman по выбранным фичам"]
  deps --> provision["провижн выбранных профилей"]
  provision --> cp["перед рецептом: clean_profile (только выбранные профили)"]
  provision --> plug["плагин профиля skills/claudefiles: хуки и MCP, потом settings и rules, потом снятие старого"]
  provision --> out1["claude -> vanilla"]
  provision --> out2["claude-super -> super"]
  out1 --> ux1["бейдж в статуслайне, звук хода"]
  out2 --> ux2["бейдж, звук хода, dotnet-nudge в .NET"]
```
