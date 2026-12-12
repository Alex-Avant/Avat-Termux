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
git clone <url-del-repositorio> avant-termux
cd avant-termux
bash install.sh
```

Cuando se configure el repositorio público, se podrá instalar con este patrón,
reemplazando `OWNER` en ambas URL:

```bash
export AVT_REPO_URL="https://github.com/OWNER/avant-termux.git"
curl -fsSL "https://raw.githubusercontent.com/OWNER/avant-termux/main/install.sh" | bash
```

El instalador bootstrap clona el repositorio en
`~/.local/share/avant-termux` y ejecuta el instalador local. Ejecuta `curl | bash`
solo si confías en el repositorio y has revisado el instalador. Falta configurar
la URL pública del proyecto.

## Comandos

```text
avt                         Abrir el menú interactivo
avt doctor                  Revisar Termux, RAM y herramientas instaladas
avt install dev             Seleccionar e instalar herramientas de desarrollo
avt install ai              Seleccionar e instalar agentes de código IA
avt install --yes dev       Instalar explícitamente todo un grupo
avt secrets set [NOMBRE]    Guardar una clave sin pasar su valor como argumento
avt secrets list            Listar nombres de claves (valores enmascarados)
avt init [NOMBRE] [PLANTILLA] Crear un proyecto
avt init --agents-only      Añadir AGENTS.md al proyecto actual
avt init --agents-only --force Reemplazarlo con copia de seguridad
avt version                 Mostrar la versión
```

Sin `gum`, la instalación pregunta por cada paquete desde una terminal. En una
sesión no interactiva se detiene, salvo que se indique `--yes` explícitamente.

Plantillas disponibles: `node-ts`, `node-api` y `next-web`. Los proyectos usan
pnpm, límites conservadores de concurrencia e incluyen un `AGENTS.md` adaptado a
las restricciones de Termux.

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
