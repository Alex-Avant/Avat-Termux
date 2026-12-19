# AGENTS.md — __PROJECT_NAME__

## Entorno (Termux / Android)
- Plataforma: Android Termux, sin root, `systemd` ni Docker nativo.
- Arquitectura: `__ARCH__`; usa paquetes compilados para Termux/Bionic.
- Stack: `__STACK__`.
- Runtime: Python instalado desde `pkg` y dependencias gestionadas por `uv`.
- No descargues intérpretes Python independientes ni instales paquetes globalmente con `pip`.
- No asumas que wheels de Linux/glibc funcionan en Termux; prefiere dependencias pure Python o paquetes disponibles en `pkg`.
- Mantén `.venv` dentro del proyecto y no lo muevas a `/sdcard` o `~/storage/shared`.
- Nunca uses `sudo`, root, `systemd` ni servicios en segundo plano; verifica el espacio libre antes de descargas grandes.
- No guardes API keys en el repositorio ni en logs; usa variables de entorno o `avt secrets`/`avt run`.

## Flujo y estándares
- Declara dependencias en `pyproject.toml`; conserva `uv.lock` bajo control de versiones.
- Usa `uv run ...` para ejecutar comandos del proyecto y `uv add` para añadir dependencias.
- Este proyecto usa el Python del sistema; la descarga automática de intérpretes está desactivada en `pyproject.toml`.
- Mantén compatibilidad con el rango `requires-python` declarado por el proyecto.
- Añade pruebas para cambios de comportamiento y ejecútalas con `uv run pytest` si pytest está configurado.
- Al proponer cambios de varios archivos, lista los archivos afectados y los comandos de verificación.
- Mantén scripts concisos, idempotentes y compatibles con pantallas móviles.
