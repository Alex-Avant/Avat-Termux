# Avant Termux

Avant Termux (`avt`) es un entorno modular de desarrollo para Android con
Termux. Es un proyecto independiente inspirado en el flujo modular de
[Core-Termux](https://github.com/DevCoreXOfficial/core-termux), que ya no recibe
mantenimiento. Avant Termux tiene implementación propia y licencia MIT.

Su sello distintivo es la **seguridad reversible**: cada cambio del entorno crea
un snapshot ligero y puedes revisar o deshacer la configuración y el registro
con `avt rollback`, sin tocar tus secretos ni archivos personales ajenos a
Avant.

## Requisitos

- Termux en Android (aarch64 es la arquitectura objetivo principal).
- Conexión a Internet para instalar paquetes.

El instalador instala `git`, `jq`, `curl`, `gum` y `fzf` como herramientas base.

## Instalación desde un checkout local

```bash
git clone https://github.com/Alex-Avant/Avat-Termux.git
cd Avat-Termux
bash install.sh
```

Para instalar una release fijada, configura el remoto y el tag:

```bash
export AVT_REPO_URL="https://github.com/Alex-Avant/Avat-Termux.git"
export AVT_REF="v1.3.0"
curl -fsSL "https://raw.githubusercontent.com/Alex-Avant/Avat-Termux/${AVT_REF}/install.sh" | bash
```

El instalador bootstrap clona el repositorio en
`~/.local/share/avant-termux` y ejecuta el instalador local. Ejecuta `curl | bash`
solo si confías en el repositorio y has revisado el instalador. Volver a ejecutar
el bootstrap no cambia automáticamente el checkout existente; usa `avt update`
para actualizar una instalación administrada.

## Interfaz: guiada y experta

- `avt` sin argumentos abre el **dashboard guiado**, pensado para usuarios
  primerizos: preparar el entorno, crear proyectos, gestionar herramientas, ver
  salud, Time Machine, perfiles y secretos. La primera vez muestra un
  onboarding breve que puedes omitir o repetir con `avt onboarding`.
- Cualquier subcomando (`avt install dev`, `avt list`, `avt status`, etc.)
  funciona directo en **estilo experto**, ideal para scripts y usuarios
  avanzados.
- `avt mode expert` o `avt mode guided` cambia el modo del panel; también se
  puede forzar con `AVT_UI=expert` o `avt --expert`.
- Salida adaptable al ancho de pantalla, con símbolos y texto (no depende solo
  del color). Respeta `NO_COLOR`; `--plain` / `AVT_PLAIN=1` produce salida plana
  sin estilos y `--json` está disponible en `list`, `status`, `doctor`,
  `snapshot list`, `history` y los comandos `workspace`.

## Comandos principales

```text
avt                             Abrir el dashboard guiado
avt onboarding [--skip]         Asistente de primera ejecución
avt mode [guided|expert]        Consultar o cambiar el modo del panel
avt init [nombre] [plantilla]   Crear proyecto (node-ts | node-api | next-web | py-cli)
avt init --agents-only [--force] Añadir AGENTS.md al proyecto actual
avt install [--yes] [--dry-run] GRUPO  Instalar dev, ai, python, shell o terminal
avt list [--wide] [--json] [grupo]     Inventario compacto, extendido o JSON
avt search [--json] [--group GRUPO] TEXTO... Buscar en el catálogo de herramientas
avt show [--json] NOMBRE        Ficha de una herramienta (fuente, estado, comando)
avt status [--json]             Resumen de salud del entorno
avt blueprint list [--json]     Lista entornos recomendados (esencial, ai-dev, python-cli, web-mobile)
avt blueprint show ID [--json]  Muestra un blueprint y su plan
avt blueprint apply ID [--dry-run] [--yes] [--project NOMBRE] Aplica un blueprint
avt workspace init|list|show|doctor|sync|export  Gestiona proyectos reproducibles
avt adopt [--yes] [--dry-run] [grupo] [NOMBRE...] Adoptar herramientas detectadas
avt reconcile [--apply] [--yes] [--dry-run] [grupo] Revisar o limpiar registros obsoletos
avt upgrade --system [--yes] [--dry-run] Actualizar todos los paquetes de Termux
avt upgrade --all [--yes] [--dry-run]    Actualizar herramientas NPM/OpenCode gestionadas
avt upgrade [--yes] [--dry-run] NOMBRE... Actualizar herramientas gestionadas
avt uninstall [--yes] [--dry-run] [grupo] [NOMBRE...] Desinstalar herramientas gestionadas
avt snapshot [list [--json]|create [NOMBRE]|show [ID]|delete [--yes] ID]
avt rollback [--dry-run] [--packages] [--yes] [ID] Restaurar snapshot
avt history [--json] [N]        Historial de acciones
avt logs [N]                    Logs recientes (`--path` muestra la ruta)
avt export [--stdout] [--output ARCHIVO] Exportar perfil reproducible sin secretos
avt apply [--dry-run] [--yes] [ARCHIVO]  Aplicar perfil con simulación previa
avt run <herramienta> [args]    Ejecutar con secretos solo en el proceso hijo
avt shell setup|status|restore   Configurar o revisar Zsh/banner sin perder la copia previa
avt shell banner install [auto|bash|zsh] Instalar o refrescar el banner en bash/zsh
avt shell banner status          Revisar banner, shell activo y archivo rc
avt shell legacy disable <rc>    Comentar el banner legado de Core-Termux con copia
avt shell font install           Instalar Meslo Nerd Font incluida
avt shell font set <archivo.ttf> Instalar una fuente propia con respaldo
avt shell font restore           Restaurar la fuente anterior
avt update                      Actualizar la instalación administrada a un tag estable
avt secrets set [NOMBRE]        Guardar una API key (chmod 600)
avt secrets list|check|remove NOMBRE  Listar, verificar o eliminar claves
avt doctor [--json] [--fix [--dry-run] [--yes]] Auditar Termux, RAM, glibc y herramientas
avt repair [--dry-run] [--yes] [--json] Reparar permisos, estado y banner de forma segura
avt self-check [--json]         Verificar la instalación sin modificar nada
avt completions bash|zsh        Generar script de autocompletado
avt version                     Mostrar la versión
```

Sin `gum`, la instalación pregunta por cada paquete desde una terminal. En una
sesión no interactiva se detiene, salvo que se indique `--yes` explícitamente.

Plantillas disponibles: `node-ts`, `node-api`, `next-web` y `py-cli`. Las
plantillas Node usan pnpm y límites conservadores de concurrencia; `py-cli` usa
Python del sistema y uv, sin dependencias externas. Cada una incluye un
`AGENTS.md` adaptado a su stack y a las restricciones de Termux.

El grupo `terminal` instala opcionalmente eza, Starship, lazygit y direnv. La
instalación no altera archivos de configuración de shell; direnv y Starship
requieren activación/configuración manual.

El grupo `shell` instala Zsh, Git y completados. Después, `avt shell setup`
instala Oh My Zsh/Powerlevel10k cuando faltan, configura un banner compacto y
refresca siempre la copia gestionada `~/.config/avant/banner.zsh` si el
framework la actualizó. Antes de editar `~/.zshrc` crea una copia de seguridad;
`avt shell restore` restaura esa copia. El comando no cambia la shell
predeterminada de Termux.

Hay dos banners distintos: el del **dashboard** (se genera al ejecutar `avt`) y
el del **inicio de terminal** (se carga desde `.zshrc` o `.bashrc`). El banner de
shell es compatible con Bash y Zsh: si tu shell activa es Bash, `avt shell setup`
lo añade a `~/.bashrc` sin obligarte a cambiar de shell. También puedes usar
`avt shell banner install [auto|bash|zsh]`, revisar su estado con
`avt shell banner status` o refrescarlo tras una actualización. Si detecta un
banner legado de Core-Termux, avisa y ofrece comentarlo con copia de seguridad;
también puedes ejecutar `avt shell legacy disable ~/.zshrc`.

Powerlevel10k necesita una Nerd Font para mostrar correctamente sus símbolos.
El proyecto incluye MesloLGS NF Regular (`Apache-2.0`, atribución en
`assets/fonts/LICENSE.txt`): `avt shell font install` la instala y guarda una
copia de la fuente anterior. Para usar otro archivo, ejecuta
`avt shell font set "/ruta/a/otra-fuente.ttf"`. `avt shell font restore` recupera
la fuente anterior. Reinicia Termux después de cambiarla.

El grupo `python` instala Python y uv desde los repositorios de Termux. La
plantilla `py-cli` utiliza el intérprete Python del sistema, crea un `uv.lock`
y desactiva la descarga automática de intérpretes. Para ejecutar el ejemplo:

```bash
cd demo
uv run main.py
```

`avt update` actualiza únicamente el framework, no los paquetes de Termux. Por
seguridad solo funciona con instalaciones creadas por el bootstrap. Un checkout
local se actualiza manualmente con `git pull --ff-only`.

El grupo `ai` incluye OpenCode, Gemini CLI y Claude Code. Los tres se muestran
juntos en un único selector, aunque se instalan por rutas distintas: OpenCode usa
el binario Linux ARM64 oficial fijado en el manifiesto y verificado por SHA-256,
ejecutado mediante glibc-runner. Es una ruta de compatibilidad de Avant: upstream
no declara Android como plataforma soportada. Otros binarios `termux_bin` futuros
usan el mismo instalador genérico guiado por manifiesto. Ollama está excluido
por ahora.

## Gestión del entorno

`avt list [grupo]` muestra un inventario compacto que se adapta al ancho de la
pantalla, sin desplazamiento horizontal. Los estados `Avant`, `Avant*`,
`Externo` y `Falta` indican, respectivamente, herramienta gestionada, registro sin
detectar, instalación externa y herramienta ausente. `avt list --wide` añade
descripciones y estados detallados manteniendo el texto dentro del ancho;
`avt list --json` ofrece la misma información para scripts.

El registro se guarda en `~/.config/avant/installed.json` (esquema v2 con fecha,
grupo, versión y origen) y solo se actualiza tras cada instalación correcta.
Los registros v1 se migran automáticamente. `avt adopt` permite incorporar
herramientas ya instaladas sin volver a descargarlas y verifica su presencia
antes de registrarlas. `avt reconcile` muestra en modo simulación los registros
obsoletos; con `--apply` solo elimina esas entradas del registro, nunca
desinstala paquetes.

Termux usa lanzamiento continuo y no admite actualizaciones parciales. Para
actualizar paquetes del sistema, ejecuta `avt upgrade --system`; el comando pide
confirmación salvo que se use `--yes`. Para actualizar herramientas globales NPM
u OpenCode, usa `avt upgrade --all` o `avt upgrade NOMBRE...`.

`avt uninstall` solo puede retirar herramientas registradas por Avant. Nunca
elimina herramientas base (`git`, `jq`, `curl`, `gum`, `fzf`), dependencias en
forma automática ni configuraciones personales. OpenCode solo se retira si el
wrapper pertenece a Avant.

Todas las operaciones que modifican el entorno aceptan `--dry-run` para simular
sin tocar nada.

## Catálogo y blueprints

`avt search <texto>` consulta todos los manifiestos y muestra coincidencias con
su estado actual (`Avant`, `Externo`, `Falta`, etc.). Admite `--group GRUPO` y
`--json`. `avt show <nombre>` muestra la ficha de una herramienta: grupo,
descripción, fuente, estado, versión/SHA-256 si es un binario Termux y comando
sugerido (`avt adopt`, `avt install`, `avt list --wide`).

Los blueprints son entornos recomendados guardados como perfiles Avant con
metadatos (`name`, `description`, `template`) en `registry/blueprints/`:

- `esencial`: entorno base de desarrollo + Zsh con banner Avant.
- `ai-dev`: entorno base + Python + OpenCode, Gemini CLI y Claude Code.
- `python-cli`: Python + uv y proyecto inicial con la plantilla `py-cli`.
- `web-mobile`: entorno base Node.js/TypeScript + pnpm y proyecto `node-ts`.

```bash
avt blueprint list
avt blueprint show esencial
avt blueprint apply esencial --dry-run
avt blueprint apply esencial --yes
avt blueprint apply python-cli --yes --project mi-cli
```

`avt blueprint apply` reutiliza el motor de perfiles: muestra qué adoptaría,
instalaría o ya gestiona, pide confirmación, crea un snapshot previo y, si el
blueprint tiene plantilla, crea el proyecto al terminar.

## Workspaces reproducibles

Los proyectos creados con `avt init` o `avt blueprint apply --project NOMBRE`
incluyen `.avant/project.json`, un manifiesto pequeño sin secretos que registra
el stack, plantilla, blueprint, herramientas requeridas y versión de Avant.

```bash
avt workspace init --template py-cli
avt workspace list
avt workspace show
avt workspace doctor --json
avt workspace sync --dry-run
avt workspace sync --yes
avt workspace export --stdout
```

`workspace doctor` comprueba el archivo de proyecto, lockfile, herramientas,
`AGENTS.md`, `.gitignore` y compatibilidad conocida con Termux. `--fix` solo
sincroniza archivos gestionados por Avant; no instala dependencias ni crea
lockfiles automáticamente. `workspace sync` es idempotente y mantiene un bloque
delimitado en `AGENTS.md`, conservando el contenido personal fuera del bloque.

Cada sincronización crea un snapshot asociado al workspace. El rollback restaura
el manifiesto y el bloque de `AGENTS.md`, pero nunca toca `node_modules`, `.venv`,
`.git`, secretos ni archivos personales.

## Time Machine (entorno reversible)

Cada operación que modifica el entorno (`install`, `upgrade`, `uninstall`,
`adopt --apply`, `reconcile --apply`, `shell`, `apply`, `workspace sync` y
`update`) crea antes un
snapshot automático ligero en `~/.local/share/avant/snapshots`. Los snapshots
guardan el registro, la configuración de Avant, los bloques gestionados de
`.zshrc`/`.bashrc` y los punteros de respaldo de shell/fuente. **Nunca** incluyen
`secrets.env` ni binarios grandes.

- `avt snapshot create [NOMBRE]` crea un snapshot manual.
- `avt snapshot list [--json]` lista los snapshots disponibles.
- `avt snapshot show [ID]` muestra detalles y cambios frente al estado actual.
- `avt snapshot delete [--yes] ID` elimina un snapshot.
- `avt rollback [--dry-run] [--packages] [--yes] [ID]` restaura configuración y
  registro desde un snapshot (por defecto el más reciente). Antes de confirmar
  muestra un diff. Con `--packages` además retira herramientas gestionadas que se
  añadieron después del snapshot (best-effort); no baja versiones de paquetes de
  Termux porque el repositorio es rolling release y no reinstala herramientas
  ausentes. Antes de restaurar crea un snapshot de seguridad para que el propio
  rollback sea reversible.
- `avt history [--json] [N]` muestra las acciones recientes; `avt logs [N]`
  muestra el log resumido en `~/.local/state/avant/logs/avt.log`.

Retención por defecto: últimos 10 snapshots automáticos y 20 manuales.

## Perfiles reproducibles

`avt export` guarda en `avant.profile.json` (o `--stdout`) un perfil declarativo
sin secretos con las herramientas gestionadas por grupo, ajustes de UI, heap de
Node, estado de shell/fuente y versión de Avant.

`avt apply --dry-run perfil.json` muestra qué herramientas adoptaría, instalaría
o ya gestiona, y qué ajustes aplicaría. `avt apply --yes perfil.json` aplica el
perfil usando los mismos instaladores verificados y crea snapshots antes de
cambiar nada. Las herramientas gestionadas que no estén en el perfil se
conservan. `avt apply` es ideal para migrar de teléfono o compartir una
configuración reproducible.

## Reparación segura

`avt repair --dry-run` (o `avt doctor --fix --dry-run`) muestra las correcciones
seguras detectadas sin tocar nada. `avt repair --yes` (o `avt doctor --fix`)
aplica solo reparaciones seguras y reversibles:

- permisos de `~/.config/avant`, `installed.json`, `config.json`, `secrets.env`,
  historial, logs y directorio de snapshots;
- registros de estado ausentes, v1 pendientes de migrar, corruptos o con
  estructura inválida (se respalda el archivo corrupto en `backups/` antes de
  reiniciar);
- `config.json` o líneas corruptas del historial (con copia de seguridad);
- banner de shell ausente o desactualizado y banners legados de Core-Termux;
- marcadores inconsistentes en wrappers de binarios Avant.

Cada reparación crea un snapshot previo, queda en `avt history` y nunca borra
archivos personales ni valores de secretos. Los problemas que requieren
reinstalar algo (por ejemplo un wrapper ausente) se muestran como avisos con el
comando recomendado.

`avt self-check` y `avt doctor` son de solo lectura; `avt self-check --json`
ofrece el mismo diagnóstico en JSON para scripts y CI, incluyendo el workspace
actual cuando existe.

## Seguridad

- Las claves se guardan en `~/.config/avant/secrets.env` con permisos `0600`.
- Introduce los valores mediante el prompt oculto o stdin; no los pases como
  argumentos del comando.
- `avt secrets check` verifica permisos y formato sin mostrar valores.
- `avt run <herramienta>` carga las claves solo en el proceso hijo, sin
  exportarlas de forma permanente en la sesión actual.
- Los logs, el historial, los snapshots y los perfiles exportados nunca incluyen
  valores de secretos.
- Revisa los manifiestos antes de usar `avt install --yes`.

## Comprobaciones de desarrollo

Ejecuta los smoke tests con:

```bash
bash tests/smoke.sh
```

Los scripts también se validan con `bash -n`. Se recomienda ShellCheck cuando
esté disponible (`pkg install shellcheck`).

## Solución de problemas

- `No mirror or mirror group selected`, `None of the mirrors are accessible` o
  `Failed to fetch` al instalar paquetes: revisa tu conexión y elige un mirror
  accesible con `termux-change-repo`; después vuelve a intentarlo. Avant no cambia
  mirrors automáticamente ni desactiva verificaciones de integridad.
- `unsupported platform` al instalar OpenCode: significa que se usó el paquete
  NPM, que no declara Android como plataforma soportada. Actualiza a esta
  versión y selecciona OpenCode desde `avt install ai` para usar el binario
  ARM64 verificado por checksum.
- `avt update` indica que no es una instalación administrada: el checkout no fue
  creado por el bootstrap. Actualízalo manualmente con
  `git -C "$AVT_ROOT" pull --ff-only`, o reinstala desde una release para usar
  `avt update`.
- El prompt no muestra los iconos: instala la fuente incluida con
  `avt shell font install`, reinicia Termux y ejecuta `p10k configure`.
- El banner nuevo solo aparece dentro de `avt` y no al abrir una terminal:
  ejecuta `avt shell banner status` para ver si falta el bloque en tu rc activo
  o si la copia está desactualizada; después ejecuta `avt shell setup` o
  `avt shell banner install`. Si tu terminal usa Bash, el bloque se instala en
  `~/.bashrc`. Abre una terminal nueva para verlo.
- Un cambio rompió algo: ejecuta `avt rollback --dry-run`, revisa el diff y
  confirma con `avt rollback --yes`.

Para revisar cualquiera de estos estados sin modificar nada:

```bash
avt self-check
```

## Publicar una release

La versión activa está en `VERSION`; debe coincidir con el tag `vMAJOR.MINOR.PATCH`.
El workflow corre al subir el tag; crea la GitHub Release cuando los checks pasen.
Para publicar esta versión:

```bash
git push origin main
git tag -a v1.3.0 -m "Avant Termux v1.3.0"
git push origin v1.3.0
```

Al subir el tag, el workflow de CI ejecuta los checks y publica automáticamente
la GitHub Release con las notas de [CHANGELOG.md](CHANGELOG.md).

## Licencia

MIT. Consulta [LICENSE](LICENSE).
