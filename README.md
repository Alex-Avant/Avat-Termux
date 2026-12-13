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

También se puede instalar mediante `curl | bash`:

```bash
export AVT_REPO_URL="https://github.com/Alex-Avant/Avat-Termux.git"
curl -fsSL "https://raw.githubusercontent.com/Alex-Avant/Avat-Termux/main/install.sh" | bash
```

El instalador bootstrap clona el repositorio en
`~/.local/share/avant-termux` y ejecuta el instalador local. Ejecuta `curl | bash`
solo si confías en el repositorio y has revisado el instalador.

## Comandos

```text
avt                         Abrir el menú interactivo
avt doctor                  Revisar Termux, RAM y herramientas instaladas
avt install dev             Seleccionar e instalar herramientas de desarrollo
avt install ai              Seleccionar e instalar agentes de código IA
avt install python          Instalar Python + uv (opcional)
avt install terminal        Instalar utilidades CLI opcionales
avt install --yes dev       Instalar explícitamente todo un grupo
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

El grupo `python` instala Python y uv desde los repositorios de Termux. La
plantilla `py-cli` utiliza el intérprete Python del sistema, crea un `uv.lock`
y desactiva la descarga automática de intérpretes. Para ejecutar el ejemplo:

```bash
cd demo
uv run main.py
```

El grupo `ai` incluye OpenCode, Gemini CLI y Claude Code. Ollama está excluido
por ahora.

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

## Licencia

MIT. Consulta [LICENSE](LICENSE).
