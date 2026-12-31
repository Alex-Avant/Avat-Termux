#!/usr/bin/env bash
set -Eeuo pipefail

# Renderiza prompts/AGENTS.base.md sustituyendo placeholders sin depender de sed
avt_render_agents_content() {
  local project_name="$1"
  local stack_label="$2"
  local template_file="${3:-${AVT_ROOT}/prompts/AGENTS.base.md}"
  if [[ ! -f "$template_file" ]]; then
    avt_err "No se encontró la plantilla: ${template_file}"
    return 1
  fi

  local arch heap_mb content
  arch="$(uname -m)"
  heap_mb="$(avt_calc_node_ram_mb)"
  content="$(<"$template_file")"

  content="${content//__PROJECT_NAME__/$project_name}"
  content="${content//__STACK__/$stack_label}"
  content="${content//__ARCH__/$arch}"
  content="${content//__NODE_HEAP_MB__/$heap_mb}"

  printf '%s\n' "$content"
}

avt_render_agents_md() {
  local target_dir="$1"
  local project_name="$2"
  local stack_label="$3"
  local template_file="${4:-${AVT_ROOT}/prompts/AGENTS.base.md}"
  local output_file="${target_dir}/AGENTS.md"
  local content

  content="$(avt_render_agents_content "$project_name" "$stack_label" "$template_file")" || return 1
  {
    printf '%s\n' '# >>> avt:workspace-agents >>>'
    printf '%s\n' "$content"
    printf '%s\n' '# <<< avt:workspace-agents <<<'
  } > "$output_file"
  avt_ok "AGENTS.md inyectado en ${output_file}"
}

avt_write_common_files() {
  local target_dir="$1"
  local include_pnpm_config="${2:-true}"

  if [[ ! -e "${target_dir}/.gitignore" ]]; then
    cat > "${target_dir}/.gitignore" <<'EOF'
node_modules/
dist/
.next/
out/
coverage/
.turbo/
.vercel/
.pnpm-store/
*.tsbuildinfo
.venv/
venv/
__pycache__/
*.py[cod]
.pytest_cache/
.mypy_cache/
.ruff_cache/
.env
.env.*
!.env.example
!.env.template
.npmrc
!.npmrc.example
*.log
.DS_Store
EOF
  fi

  # pnpm 11 no lee opciones generales desde .npmrc.
  if [[ "$include_pnpm_config" == "true" && ! -e "${target_dir}/pnpm-workspace.yaml" ]]; then
    cat > "${target_dir}/pnpm-workspace.yaml" <<'EOF'
networkConcurrency: 4
childConcurrency: 2
EOF
  fi
}

avt_scaffold_python_cli() {
  local target_dir="$1"
  local project_name="$2"

  mkdir -p "$target_dir"
  avt_write_common_files "$target_dir" false

  cat > "${target_dir}/pyproject.toml" <<EOF
[project]
name = "${project_name}"
version = "0.1.0"
description = "Aplicación Python para Termux"
readme = "README.md"
requires-python = ">=3.12"
dependencies = []

[tool.uv]
package = false
python-downloads = "never"
EOF

  printf '# %s\n\n' "$project_name" > "${target_dir}/README.md"
  cat >> "${target_dir}/README.md" <<'EOF'
Aplicación Python para Termux. Usa el intérprete Python del sistema y uv para
sincronizar el entorno local.

```bash
uv run main.py
```
EOF

  cat > "${target_dir}/main.py" <<EOF
import platform


def main() -> None:
    print(f"${project_name} listo con Python {platform.python_version()} ({platform.machine()})")


if __name__ == "__main__":
    main()
EOF

  avt_render_agents_md \
    "$target_dir" \
    "$project_name" \
    "Python de Termux + uv (aplicación sin empaquetar)" \
    "${AVT_ROOT}/prompts/AGENTS.python.base.md"
}

avt_scaffold_node_ts() {
  local target_dir="$1"
  local project_name="$2"

  mkdir -p "${target_dir}/src"
  avt_write_common_files "$target_dir"

  cat > "${target_dir}/package.json" <<EOF
{
  "name": "${project_name}",
  "version": "0.1.0",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "tsx watch src/index.ts",
    "build": "tsc",
    "start": "node dist/index.js",
    "typecheck": "tsc --noEmit"
  },
  "devDependencies": {
    "@types/node": "^22.0.0",
    "tsx": "^4.19.0",
    "typescript": "^5.7.0"
  }
}
EOF

  cat > "${target_dir}/tsconfig.json" <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "rootDir": "src",
    "outDir": "dist",
    "strict": true,
    "esModuleInterop": true,
    "skipLibCheck": true,
    "forceConsistentCasingInFileNames": true
  },
  "include": ["src"]
}
EOF

  cat > "${target_dir}/src/index.ts" <<EOF
const appName = "${project_name}";

async function main(): Promise<void> {
  console.log(\`[\${appName}] listo en Node \${process.version} (\${process.arch})\`);
}

main().catch((err) => {
  console.error("Error fatal:", err);
  process.exit(1);
});
EOF

  avt_render_agents_md "$target_dir" "$project_name" "Node.js + TypeScript (ESM, pnpm, tsx)"
}

avt_scaffold_node_api() {
  local target_dir="$1"
  local project_name="$2"

  mkdir -p "${target_dir}/src"
  avt_write_common_files "$target_dir"

  cat > "${target_dir}/package.json" <<EOF
{
  "name": "${project_name}",
  "version": "0.1.0",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "tsx watch src/server.ts",
    "build": "tsc",
    "start": "node dist/server.js",
    "typecheck": "tsc --noEmit"
  },
  "dependencies": {
    "hono": "^4.6.0",
    "@hono/node-server": "^1.13.0"
  },
  "devDependencies": {
    "@types/node": "^22.0.0",
    "tsx": "^4.19.0",
    "typescript": "^5.7.0"
  }
}
EOF

  cat > "${target_dir}/tsconfig.json" <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "rootDir": "src",
    "outDir": "dist",
    "strict": true,
    "esModuleInterop": true,
    "skipLibCheck": true,
    "forceConsistentCasingInFileNames": true
  },
  "include": ["src"]
}
EOF

  cat > "${target_dir}/src/server.ts" <<EOF
import { serve } from "@hono/node-server";
import { Hono } from "hono";

const app = new Hono();
const port = Number(process.env.PORT ?? 3000);

app.get("/health", (c) =>
  c.json({
    ok: true,
    service: "${project_name}",
    arch: process.arch,
    timestamp: new Date().toISOString()
  })
);

serve({ fetch: app.fetch, port }, (info) => {
  console.log(\`API escuchando en http://localhost:\${info.port}/health\`);
});
EOF

  avt_render_agents_md "$target_dir" "$project_name" "Node.js + TypeScript + Hono API (pure-JS, pnpm)"
}

avt_scaffold_next_web() {
  local target_dir="$1"
  local project_name="$2"

  avt_info "Creando aplicación Next.js + TypeScript con pnpm..."
  pnpm dlx create-next-app@latest "$target_dir" \
    --ts \
    --eslint \
    --tailwind \
    --app \
    --src-dir \
    --use-pnpm \
    --no-turbopack \
    --import-alias "@/*" \
    --yes

  # Asegurar script dev con --webpack y añadir typecheck
  if [[ -f "${target_dir}/package.json" ]]; then
    local tmp_pkg
    tmp_pkg="$(mktemp)"
    jq '.scripts.dev = "next dev --webpack" | .scripts.typecheck = "tsc --noEmit"' \
      "${target_dir}/package.json" > "$tmp_pkg"
    mv "$tmp_pkg" "${target_dir}/package.json"
  fi

  avt_write_common_files "$target_dir"
  avt_render_agents_md "$target_dir" "$project_name" "Next.js + TypeScript + Tailwind (pnpm, dev --webpack)"
}

avt_init_run() {
  # Modo rápido: inyectar solo AGENTS.md en el directorio actual
  if [[ "${1:-}" == "--agents-only" || "${1:-}" == "agents" ]]; then
    local force="false"
    local arg
    shift
    while (($#)); do
      arg="$1"
      shift
      case "$arg" in
        --force) force="true" ;;
        *) avt_err "Opción desconocida para init --agents-only: ${arg}"; return 2 ;;
      esac
    done

    local cur_name
    cur_name="$(basename "$PWD")"
    if [[ -e "${PWD}/AGENTS.md" || -L "${PWD}/AGENTS.md" ]]; then
      if [[ ! -f "${PWD}/AGENTS.md" || -L "${PWD}/AGENTS.md" ]]; then
        avt_err "${PWD}/AGENTS.md existe pero no es un archivo regular; no se modificó."
        return 1
      fi
      if [[ "$force" != "true" ]]; then
        avt_err "Ya existe ${PWD}/AGENTS.md; no se sobrescribió. Usa --force para reemplazarlo conservando una copia."
        return 1
      fi
      local backup_file
      backup_file="$(mktemp "${PWD}/AGENTS.md.bak.XXXXXX")"
      cp -p "${PWD}/AGENTS.md" "$backup_file"
      avt_warn "Copia previa guardada en ${backup_file}"
    fi
    avt_render_agents_md "$PWD" "$cur_name" "Proyecto existente en Termux (Node.js/TypeScript + pnpm)"
    return 0
  fi

  # Alerta si el usuario está en /sdcard o ~/storage (rompe symlinks de pnpm)
  if [[ "$PWD" == /sdcard* || "$PWD" == */storage/* ]]; then
    avt_warn "Estás en almacenamiento compartido de Android (${PWD}), con limitaciones de permisos y enlaces simbólicos."
    avt_warn "Se recomienda crear proyectos dentro de ~/projects."
  fi

  local project_name="${1:-}"
  local template="${2:-}"

  if [[ -z "$project_name" ]]; then
    if avt_has gum; then
      project_name="$(gum input --placeholder "Nombre del proyecto (ej: mi-app-api)")"
    else
      read -rp "Nombre del proyecto: " project_name
    fi
  fi

  if [[ ! "$project_name" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
    avt_err "Nombre inválido: '${project_name}'. Usa minúsculas, números, guiones o puntos."
    return 1
  fi

  local target_dir="${PWD}/${project_name}"
  if [[ -e "$target_dir" ]]; then
    avt_err "Ya existe un archivo o carpeta en: ${target_dir}"
    return 1
  fi

  if [[ -z "$template" ]]; then
    if avt_has gum; then
      local choice
      choice="$(gum choose \
        "node-ts   — Node.js + TypeScript CLI/App ligera (tsx + pnpm)" \
        "node-api  — API REST TypeScript con Hono (cero binarios nativos)" \
        "next-web  — Next.js + Tailwind + TS optimizado (--webpack)" \
        "py-cli    — Aplicación Python mínima con uv")"
      template="${choice%% *}"
    else
      template="node-ts"
    fi
  fi

  case "$template" in
    node-ts|node-api|next-web)
      if ! avt_has node || ! avt_has pnpm; then
        avt_err "La plantilla ${template} requiere Node.js y pnpm. Ejecuta primero: avt install dev"
        return 1
      fi
      ;;
    py-cli)
      if ! avt_has python || ! avt_has uv; then
        avt_err "La plantilla py-cli requiere Python y uv. Ejecuta primero: avt install python"
        return 1
      fi
      ;;
    *)
      avt_err "Plantilla desconocida: '${template}'. Opciones: node-ts | node-api | next-web | py-cli"
      return 1
      ;;
  esac

  case "$template" in
    node-ts)
      avt_scaffold_node_ts "$target_dir" "$project_name"
      (cd "$target_dir" && pnpm install)
      ;;
    node-api)
      avt_scaffold_node_api "$target_dir" "$project_name"
      (cd "$target_dir" && pnpm install)
      ;;
    next-web)
      avt_scaffold_next_web "$target_dir" "$project_name"
      ;;
    py-cli)
      avt_scaffold_python_cli "$target_dir" "$project_name"
      (
        cd "$target_dir"
        uv sync --offline --python "$(command -v python)"
      )
      ;;
  esac

  # Inicializar repositorio Git si aún no existe (next-app puede crearlo)
  if avt_has git && [[ ! -d "${target_dir}/.git" ]]; then
    (
      cd "$target_dir"
      git init -b main >/dev/null 2>&1
    )
    avt_ok "Repositorio Git inicializado en rama 'main'."
  fi

  if declare -F avt_workspace_write_manifest >/dev/null 2>&1; then
    avt_workspace_write_manifest \
      "$target_dir" \
      "${AVT_WORKSPACE_BLUEPRINT:-}" \
      "$template" || return 1
  fi

  avt_ok "Proyecto '${project_name}' listo en ${target_dir}"
  if [[ "$template" == "py-cli" ]]; then
    printf '  Siguiente paso:\n    cd %s && uv run main.py\n' "$project_name"
  else
    printf '  Siguiente paso:\n    cd %s && pnpm dev\n' "$project_name"
  fi
}
