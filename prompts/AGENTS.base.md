# AGENTS.md — __PROJECT_NAME__

## Entorno de ejecución (Termux / Android)
- **Plataforma:** Android Termux (sin acceso root, sin `systemd`, sin Docker nativo).
- **Arquitectura:** `__ARCH__` (Bionic libc; binarios precompilados `x86_64` o `glibc` estándar fallarán salvo wrapper explícito).
- **Prefijo del sistema:** `$PREFIX` (`/data/data/com.termux/files/usr`). Nunca uses rutas fijas como `/usr/local/bin` o `/bin/bash`; utiliza `#!/usr/bin/env bash` o `#!/usr/bin/env node`.
- **Stack del proyecto:** `__STACK__`
- **Límite de memoria Node:** `NODE_OPTIONS="--max-old-space-size=__NODE_HEAP_MB__"` (respetar para evitar cierres por Android OOM killer).

## Reglas de paquetes y tooling
1. **Usa exclusivamente `pnpm`.** No generes `package-lock.json` ni `yarn.lock`.
2. **Evita dependencias con compilación nativa C/C++ pesada** (`node-gyp`, `sharp`, `better-sqlite3`, binarios SWC/Turbopack no soportados en Android) salvo confirmación explícita. Prioriza librerías pure-JS/TS o WASM.
3. **Next.js en Termux:** si el proyecto usa Next.js y Turbopack falla por binario nativo en Android, ejecuta el servidor con `next dev --webpack`.
4. **Sistema de archivos:** nunca sugieras mover `node_modules` a `/sdcard` o `~/storage/shared` (el almacenamiento compartido bloquea symlinks de `pnpm` y permisos de ejecución).
5. **Sin privilegios:** nunca uses `sudo`, `su`, root, `systemd` ni servicios en segundo plano; instala paquetes del sistema solo con `pkg install` y verifica espacio libre antes de descargas grandes.
6. **Secretos:** no escribas API keys en el repositorio ni en logs; usa variables de entorno o `avt secrets`/`avt run`.

## Flujo de trabajo y estándares de código
- Mantén TypeScript en modo `strict: true` y evita `any` sin justificación.
- Antes de declarar una tarea terminada, ejecuta:
  1. `pnpm run typecheck`
  2. `pnpm run build`
- Al proponer cambios de varios archivos, lista primero los archivos afectados y el comando exacto de verificación.
- Mantén las respuestas y scripts concisos, idempotentes y compatibles con pantallas móviles.

