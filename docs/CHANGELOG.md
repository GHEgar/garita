# Changelog

Todos los cambios relevantes de este proyecto se documentan en este archivo.

El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y el proyecto usa
[Versionado Semántico](https://semver.org/lang/es/).

## [Sin publicar]

### Agregado

- Adaptador `adapters/hook.sh` que corre los hooks desde Codex y Gemini CLI y traduce su entrada y su
  respuesta. En Codex, las reglas de contenido y el espejo leen `apply_patch` archivo por archivo.
- Plugin de Codex (`.codex-plugin/plugin.json`, `codex/hooks.json`) y extensión de Gemini CLI (`gemini/`).
- Con `git.push: "ask"`, los adaptadores niegan el push: Codex y Gemini CLI no pueden pedir confirmación.

## [1.5.1] - 2026-12-08

### Corregido

- `reminders.ahead` ya no cuenta los merges: tras bajar un hotfix, el merge de la bajada dejaba a
  `develop` «adelante» de `staging` sin diferencia de contenido.

## [1.5.0] - 2026-12-08

### Agregado

- `reminders.behind`: al cerrar el turno avisa si `origin/<from>` trae commits (sin contar merges)
  que `origin/<to>` no tiene, de cualquier antigüedad y aunque haya PR abierto. Pensado para que un
  hotfix baje el mismo día a las ramas de abajo. Hace fetch si el último pasa de diez minutos.

## [1.4.0] - 2026-12-07

### Agregado

- `model`: una sesión que pasó trabajo crítico queda marcada y solo deja delegar en subagentes que
  corran el modelo de `require` (override, frontmatter o el de la sesión si heredan). Un subagente en
  ese modelo también puede hacer trabajo crítico, aunque no esté en `agents`.

### Corregido

- `model` ya no bloquea como «modelo desconocido» una sesión que arrancó con el modelo requerido:
  `SessionStart` no siempre trae el modelo y `/model` al mismo modelo no dispara el cambio. Sin estado
  registrado, garita lo toma del transcript, de `ANTHROPIC_MODEL` o del `model` de los settings.

## [1.3.0] - 2026-12-07

### Agregado

- `protected`: una rama solo recibe PRs desde las ramas de `heads`, mergeados a mano. Niega el push
  directo, los commits, merges y rebases en su checkout, el PR o el cambio de base desde otra rama y
  `gh pr merge --auto` hacia ella.

### Cambiado

- `guard-pr` resuelve el repositorio también desde `git -C`, igual que `guard-git`.

## [1.2.1] - 2026-12-04

### Corregido

- `reminders.ahead` no recuerda mientras haya un PR abierto de `from` a `to`; antes insistía con
  cada commit nuevo aunque el PR ya estuviera esperando CI.

## [1.2.0] - 2026-12-04

### Agregado

- `model`: bloquea prompts, comandos, archivos y subagentes críticos si la sesión no corre el modelo
  requerido. `SessionStart` y `PostModelSwitch` guardan el modelo por sesión; sin dato, se niega.
- `gates`: `gh pr create` hacia una base protegida pide checks locales registrados con
  `bin/garita-checked` sobre el commit actual de la rama.
- `reminders`: hook `Stop` que recuerda una vez las ramas adelantadas a su destino y los commits con
  pasos manuales que no llegaron a la cola de despliegue.

## [1.1.0] - 2026-11-24

### Agregado

- `git.push: "ask"`: cada push pide confirmación, el push forzado se niega siempre y borrar refs
  remotos pide dos confirmaciones (se niega una vez y el mismo comando pregunta dentro de 10 minutos).
  El default sigue siendo `"deny"`.
- `git.extraAsk`: reglas que piden confirmación en vez de negar.
- Mensajes `confirmPushMessage`, `forcePushMessage`, `deletePushMessage` y `confirmDeleteMessage`.

### Cambiado

- Un comando con commit y push pide una sola confirmación con los dos mensajes.

## [1.0.0] - 2026-10-13

### Agregado

- Esquema JSON de `garita.json` (`schema/garita.schema.json`). Sus claves son estables desde esta versión.
- Guía de migración desde hooks propios en el README.
- Plugin de opencode (`opencode/garita.js`) que corre los mismos hooks: bloqueos, reglas de contenido y
  espejo. La confirmación de commit queda en los permisos de opencode.

### Corregido

- `grep "git push"`, `rg`, `echo` o un mensaje de commit que mencione el push ya no se bloquean: las
  comillas solo cuentan como separador si la línea tiene algo capaz de ejecutar una cadena.
- Se bloquean evasiones que pasaban: comillas o barra invertida en `git` o en el subcomando, `eval`,
  `xargs`, `find -exec`, `watch`, `doas`, `echo … | bash` y alias con `!git push` o `git config alias.x`.

## [0.3.0] - 2026-10-13

### Agregado

- Herencia de configuración: un repo cuyo `CLAUDE.md` enlaza a `<contexto>/repos/<nombre>/CLAUDE.md`
  usa el `garita.json` de ese contexto, sin espejo. También desde subdirectorios, vía git.

### Cambiado

- Sin configuración encontrada, los hooks no hacen nada. Un `{}` activa los defaults. Así el plugin se
  puede habilitar en scope de usuario.

## [0.1.0] - 2026-10-13

### Agregado

- Plugin de Claude Code con manifiesto y marketplace local en el mismo repo.
- `guard-git`: bloqueo de `git push` y sus evasiones, escritura de refs con `gh api`, reglas extra,
  rechazo de atribuciones, confirmación de commit y prohibición de `-F/--file`.
- `guard-content`: reglas de contenido por glob y regex sobre Write, Edit y MultiEdit.
- `mirror`: copia de archivos en la raíz del proyecto, por defecto `CLAUDE.md` a `AGENTS.md`.
- `bin/link-context.sh`: enlace de fichas de un repo de contexto, con `.nolink`.
- Configuración por proyecto en `.claude/garita.json` sobre `defaults.json`.
- Pruebas en `bats`, con la suite de evasiones verificada contra los hooks de origen.

### Corregido

- Un `git push` en una línea posterior de un comando multilínea ya no pasa: los saltos de línea
  cuentan como separador de comandos.
