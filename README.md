# Avant Termux

Avant Termux (`avt`) es un entorno modular de desarrollo para Android con
Termux. Es un proyecto independiente inspirado en el flujo modular de
[Core-Termux](https://github.com/DevCoreXOfficial/core-termux), que ya no recibe
mantenimiento. Avant Termux tiene implementación propia y licencia MIT.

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
export AVT_REF="v0.6.0"
curl -fsSL "https://raw.githubusercontent.com/Alex-Avant/Avat-Termux/${AVT_REF}/install.sh" | bash
```

El instalador bootstrap clona el repositorio en
`~/.local/share/avant-termux` y ejecuta el instalador local. Ejecuta `curl | bash`
solo si confías en el repositorio y has revisado el instalador. Volver a ejecutar
el bootstrap no cambia automáticamente el checkout existente; usa `avt update`
para actualizar una instalación administrada.

## Comandos

```text
avt                         Abrir el menú interactivo
avt doctor                  Revisar Termux, RAM y herramientas instaladas
avt self-check              Verificar la instalación sin modificar nada
avt install dev             Seleccionar e instalar herramientas de desarrollo
avt install ai              Seleccionar e instalar agentes de código IA
avt install python          Instalar Python + uv (opcional)
avt install shell           Instalar Zsh y completados
avt install terminal        Instalar utilidades CLI opcionales
avt install --yes dev       Instalar explícitamente todo un grupo
avt list [--wide] [grupo]   Inventario compacto o extendido
avt adopt [--yes] [grupo] [NOMBRE...] Adoptar herramientas detectadas
avt reconcile [--apply] [--yes] [grupo] Revisar o limpiar registros obsoletos
avt upgrade --system [--yes] Actualizar todos los paquetes de Termux
avt upgrade [--yes] NOMBRE... Actualizar herramientas NPM/OpenCode gestionadas
avt uninstall [--yes] [grupo] [NOMBRE...] Desinstalar herramientas gestionadas
avt update                  Actualizar Avant Termux (solo checkout administrado)
avt shell setup             Configurar Oh My Zsh, Powerlevel10k y banner
avt shell status            Revisar el estado de Zsh y Powerlevel10k
avt shell restore           Restaurar la copia previa de .zshrc
avt secrets set [NOMBRE]    Guardar una clave sin pasar su valor como argumento
avt secrets list            Listar nombres de claves (valores enmascarados)
avt init [NOMBRE] [PLANTILLA] Crear un proyecto
avt init demo py-cli        Crear una app Python con uv
avt init --agents-only      Añadir AGENTS.md al proyecto actual
avt init --agents-only --force Reemplazarlo con copia de seguridad
avt version                 Mostrar la versión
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
instala Oh My Zsh/Powerlevel10k cuando faltan y configura un banner compacto.
Antes de editar `~/.zshrc` crea una copia de seguridad; `avt shell restore`
restaura esa copia. El comando no cambia la shell predeterminada de Termux.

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
no declara Android como plataforma soportada. Ollama está excluido por ahora.

## Gestión del entorno

`avt list [grupo]` muestra un inventario compacto que se adapta al ancho de la
pantalla, sin desplazamiento horizontal. Los estados `Avant`, `Avant*`,
`Externo` y `Falta` indican, respectivamente, herramienta gestionada, registro sin
detectar, instalación externa y herramienta ausente. `avt list --wide` añade
descripciones y estados detallados manteniendo el texto dentro del ancho.

El registro se guarda en `~/.config/avant/installed.json` y solo se actualiza
después de una instalación correcta. `avt adopt` permite incorporar herramientas
ya instaladas sin volver a descargarlas, y verifica su presencia antes de
registrarlas. `avt reconcile` muestra en modo simulación los registros obsoletos;
con `--apply` solo elimina esas entradas del registro, nunca desinstala paquetes.

Termux usa lanzamiento continuo y no admite actualizaciones parciales. Para
actualizar paquetes del sistema, ejecuta `avt upgrade --system`; el comando pide
confirmación salvo que se use `--yes`. Para actualizar herramientas globales NPM
u OpenCode, usa `avt upgrade NOMBRE...`.

`avt uninstall` solo puede retirar herramientas registradas por Avant. Nunca
elimina herramientas base (`git`, `jq`, `curl`, `gum`, `fzf`), dependencias en
forma automática ni configuraciones personales. OpenCode solo se retira si el
wrapper pertenece a Avant.

## Seguridad

- Las claves se guardan en `~/.config/avant/secrets.env` con permisos `0600`.
- Introduce los valores mediante el prompt oculto o stdin; no los pases como
  argumentos del comando.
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
git tag -a v0.6.0 -m "Avant Termux v0.6.0"
git push origin v0.6.0
```

Después, crea la GitHub Release desde ese tag y añade las notas correspondientes
de [CHANGELOG.md](CHANGELOG.md).

## Licencia

MIT. Consulta [LICENSE](LICENSE).
