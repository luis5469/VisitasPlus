#!/usr/bin/env bash
# ==============================================================================
# VisitaPDV - Script de Despliegue Atómico (Estándar tipo Nemyvo)
# Stack: .NET 10 (VisitaPDV.API + VisitaPDV.Admin Blazor Server) | Rocky Linux 9
# Supervisor: systemd (visitapdv-api.service, visitapdv-admin.service)
#
# Uso:
#   ./deploy.sh deploy <commit|tag|branch> [--keep N] [--skip-fetch]
#   ./deploy.sh rollback [release_id]
#   ./deploy.sh status
#
# Principios:
#   - Construye siempre fuera de la release activa (en releases/<RELEASE_ID>).
#   - Resuelve un commit exacto y exporta un árbol limpio con git archive.
#   - Nunca imprime secretos ni contenidos de appsettings.Production.json.
#   - Intercambia current de forma atómica con mv -Tf en el mismo filesystem.
#   - Valida systemd + health checks reales; ante fallo ejecuta rollback automático.
#   - No ejecuta migraciones SQL automáticamente (requieren backup y aprobación).
# ==============================================================================

set -euo pipefail

# --- Configuración por defecto (ajustable por variables de entorno) -----------
BASE_DIR="${VISITAPDV_BASE_DIR:-/var/www/visitapdv}"
REPO_DIR="${VISITAPDV_REPO_DIR:-$BASE_DIR/repo}"
RELEASES_DIR="${VISITAPDV_RELEASES_DIR:-$BASE_DIR/releases}"
SHARED_DIR="${VISITAPDV_SHARED_DIR:-$BASE_DIR/shared}"
LOGS_DIR="${VISITAPDV_LOGS_DIR:-$BASE_DIR/logs}"
CURRENT_LINK="${VISITAPDV_CURRENT_LINK:-$BASE_DIR/current}"
LOCK_FILE="${VISITAPDV_LOCK_FILE:-$BASE_DIR/.deploy.lock}"

API_SERVICE="${VISITAPDV_API_SERVICE:-visitapdv-api.service}"
ADMIN_SERVICE="${VISITAPDV_ADMIN_SERVICE:-visitapdv-admin.service}"
API_HEALTH_URL="${VISITAPDV_API_HEALTH_URL:-http://127.0.0.1:5284/health}"
ADMIN_HEALTH_URL="${VISITAPDV_ADMIN_HEALTH_URL:-http://127.0.0.1:5050/login}"

API_CSPROJ="backend/src/VisitaPDV.API/VisitaPDV.API.csproj"
ADMIN_CSPROJ="admin/VisitaPDV.Admin/VisitaPDV.Admin.csproj"

MIN_FREE_MB="${VISITAPDV_MIN_FREE_MB:-1024}"
HEALTH_TIMEOUT_SEC="${VISITAPDV_HEALTH_TIMEOUT_SEC:-40}"
KEEP_RELEASES="${VISITAPDV_KEEP_RELEASES:-5}"

# --- Variables de estado en ejecución -----------------------------------------
LOG_FILE=""
BUILD_SRC_DIR=""
NEW_RELEASE_DIR=""
ACTIVATED=0
PREVIOUS_TARGET=""
SKIP_FETCH=0

# --- Utilidades de logging (sin secretos) -------------------------------------
init_logging() {
    mkdir -p "$LOGS_DIR"
    LOG_FILE="$LOGS_DIR/deploy_$(date +%Y%m%d_%H%M%S).log"
    touch "$LOG_FILE"
    chmod 640 "$LOG_FILE" 2>/dev/null || true
}

log() {
    local level="$1"
    shift
    local ts
    ts="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
    local msg="[$ts] [$level] $*"
    echo "$msg"
    if [[ -n "$LOG_FILE" ]]; then
        echo "$msg" >> "$LOG_FILE"
    fi
}

log_info()  { log "INFO"  "$@"; }
log_warn()  { log "WARN"  "$@"; }
log_error() { log "ERROR" "$@"; }

usage() {
    cat <<EOF
Uso:
  $0 deploy <commit|tag|branch> [--keep N] [--skip-fetch]
  $0 rollback [release_id]
  $0 status

Ejemplos:
  $0 deploy 11356ea
  $0 deploy origin/main
  $0 deploy v1.1.0 --keep 5
  $0 rollback
  $0 rollback v1.0.0
  $0 status
EOF
}

# --- Limpieza controlada ante errores -----------------------------------------
cleanup_temp() {
    if [[ -n "$BUILD_SRC_DIR" && -d "$BUILD_SRC_DIR" ]]; then
        rm -rf "$BUILD_SRC_DIR"
    fi
    rm -f "$BASE_DIR/current_tmp" 2>/dev/null || true
}

on_error() {
    local exit_code=$?
    local line_no=$1
    log_error "Fallo inesperado en línea $line_no (código de salida: $exit_code)."
    if [[ -n "$LOG_FILE" && -f "$LOG_FILE" ]]; then
        log_error "Revisa la bitácora completa en: $LOG_FILE"
    fi
    cleanup_temp
    if [[ "$ACTIVATED" -eq 0 && -n "$NEW_RELEASE_DIR" && -d "$NEW_RELEASE_DIR" ]]; then
        log_warn "Limpiando release fallida no activada: $NEW_RELEASE_DIR"
        rm -rf "$NEW_RELEASE_DIR"
    fi
    exit "$exit_code"
}

trap 'on_error $LINENO' ERR
trap 'cleanup_temp' EXIT

# --- Bloqueo de concurrencia (flock) ------------------------------------------
acquire_lock() {
    mkdir -p "$BASE_DIR"
    exec 9>"$LOCK_FILE"
    if ! flock -n 9; then
        log_error "Existe otro despliegue o rollback en curso (lock: $LOCK_FILE). Abortando."
        exit 1
    fi
}

# --- Preflight Checks ---------------------------------------------------------
preflight_common() {
    local required_cmds=(git dotnet curl flock sudo systemctl tar df readlink)
    for cmd in "${required_cmds[@]}"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            log_error "Comando requerido no encontrado: $cmd"
            exit 1
        fi
    done

    if [[ ! -d "$BASE_DIR" || ! -d "$RELEASES_DIR" || ! -d "$SHARED_DIR" ]]; then
        log_error "Estructura base incompleta en $BASE_DIR (se requieren releases/ y shared/)."
        exit 1
    fi

    if [[ -e "$CURRENT_LINK" && ! -L "$CURRENT_LINK" ]]; then
        log_error "$CURRENT_LINK es un directorio plano y no un enlace simbólico. Realiza primero la migración inicial segura (ver docs_funcionales/05_ESTANDAR_DESPLIEGUE_ATOMICO.md)."
        exit 1
    fi
}

preflight_deploy() {
    preflight_common

    if [[ ! -d "$REPO_DIR/.git" ]]; then
        log_error "No existe un repositorio Git válido en $REPO_DIR"
        exit 1
    fi

    if [[ ! -f "$SHARED_DIR/appsettings.Production.json" ]]; then
        log_error "No se encontró configuración obligatoria: $SHARED_DIR/appsettings.Production.json"
        exit 1
    fi

    local perms
    perms="$(stat -c "%a" "$SHARED_DIR/appsettings.Production.json" 2>/dev/null || echo "")"
    if [[ "$perms" != "600" && "$perms" != "640" ]]; then
        log_warn "Permisos actuales de shared/appsettings.Production.json son '$perms' (recomendado: 600)."
    fi

    local avail_mb
    avail_mb="$(df -Pm "$BASE_DIR" | awk 'NR==2 {print $4}')"
    if [[ -z "$avail_mb" || "$avail_mb" -lt "$MIN_FREE_MB" ]]; then
        log_error "Espacio en disco insuficiente en $BASE_DIR: ${avail_mb:-0} MB disponibles (mínimo requerido: ${MIN_FREE_MB} MB)."
        exit 1
    fi

    log_info "Preflight OK | .NET SDK: $(dotnet --version) | Espacio libre: ${avail_mb} MB"
}

# --- Activación atómica de symlink --------------------------------------------
switch_current_atomic() {
    local target_dir="$1"
    if [[ ! -d "$target_dir/api" || ! -d "$target_dir/admin" ]]; then
        log_error "La release destino no contiene api/ y admin/: $target_dir"
        return 1
    fi

    local tmp_link="$BASE_DIR/current_tmp"
    rm -f "$tmp_link"
    ln -s "$target_dir" "$tmp_link"
    test -d "$tmp_link/api"
    test -d "$tmp_link/admin"
    mv -Tf "$tmp_link" "$CURRENT_LINK"

    local resolved
    resolved="$(readlink -f "$CURRENT_LINK")"
    if [[ "$resolved" != "$(readlink -f "$target_dir")" ]]; then
        log_error "Verificación post-activación falló: current apunta a '$resolved' en lugar de '$target_dir'."
        return 1
    fi

    log_info "Enlace atómico actualizado: $CURRENT_LINK -> $resolved"
}

# --- Reinicio de servicios systemd y Health Checks ----------------------------
restart_services() {
    log_info "Reiniciando servicios systemd: $API_SERVICE y $ADMIN_SERVICE..."
    sudo systemctl restart "$API_SERVICE" 9>&-
    sudo systemctl restart "$ADMIN_SERVICE" 9>&-
}

wait_http_200() {
    local name="$1"
    local url="$2"
    local timeout="$3"
    local elapsed=0
    local code="000"

    while (( elapsed < timeout )); do
        code="$(curl -sS -o /dev/null -w "%{http_code}" --max-time 5 "$url" || echo "000")"
        if [[ "$code" == "200" ]]; then
            log_info "Health check OK [$name]: $url -> HTTP $code (${elapsed}s)"
            return 0
        fi
        sleep 2
        elapsed=$((elapsed + 2))
    done

    log_error "Health check FALLÓ [$name]: $url devolvió HTTP $code tras ${timeout}s"
    return 1
}

verify_runtime_health() {
    sleep 2
    if ! systemctl is-active --quiet "$API_SERVICE"; then
        log_error "El servicio $API_SERVICE no está activo tras reiniciar."
        return 1
    fi
    if ! systemctl is-active --quiet "$ADMIN_SERVICE"; then
        log_error "El servicio $ADMIN_SERVICE no está activo tras reiniciar."
        return 1
    fi

    wait_http_200 "API" "$API_HEALTH_URL" "$HEALTH_TIMEOUT_SEC" || return 1
    wait_http_200 "Admin" "$ADMIN_HEALTH_URL" "$HEALTH_TIMEOUT_SEC" || return 1
    return 0
}

# --- Aviso de cambios SQL pendientes (sin ejecutar migraciones) ---------------
check_sql_changes() {
    local new_sha="$1"
    local prev_sha=""

    if [[ -n "$PREVIOUS_TARGET" && -f "$PREVIOUS_TARGET/RELEASE_INFO.txt" ]]; then
        prev_sha="$(awk -F= '$1=="COMMIT_SHA"{print $2}' "$PREVIOUS_TARGET/RELEASE_INFO.txt" || true)"
    fi

    if [[ -n "$prev_sha" ]] && git -C "$REPO_DIR" cat-file -e "${prev_sha}^{commit}" 2>/dev/null; then
        local sql_diff
        sql_diff="$(git -C "$REPO_DIR" diff --name-only "$prev_sha" "$new_sha" -- 'scripts/*.sql' || true)"
        if [[ -n "$sql_diff" ]]; then
            log_warn "Se detectaron cambios en scripts SQL entre $prev_sha y $new_sha:"
            while IFS= read -r line; do
                [[ -n "$line" ]] && log_warn "  - $line"
            done <<< "$sql_diff"
            log_warn "Este script NO aplica migraciones de BD automáticamente. Revisa, respalda con pg_dump y aplica manualmente si corresponde."
        fi
    fi
}

# --- Retención segura de releases ---------------------------------------------
prune_old_releases() {
    local active_real=""
    [[ -L "$CURRENT_LINK" ]] && active_real="$(readlink -f "$CURRENT_LINK")"

    local prev_real=""
    if [[ -n "$PREVIOUS_TARGET" && -d "$PREVIOUS_TARGET" ]]; then
        prev_real="$(readlink -f "$PREVIOUS_TARGET")"
    fi

    mapfile -t releases < <(find "$RELEASES_DIR" -mindepth 1 -maxdepth 1 -type d -printf "%T@ %p\n" | sort -rn | awk '{print $2}')

    local total="${#releases[@]}"
    if (( total <= KEEP_RELEASES )); then
        log_info "Retención: $total release(s) encontradas (límite: $KEEP_RELEASES). Sin limpiezas."
        return 0
    fi

    local idx=0
    local removed=0
    for rel in "${releases[@]}"; do
        idx=$((idx + 1))
        if (( idx <= KEEP_RELEASES )); then
            continue
        fi
        local rel_real
        rel_real="$(readlink -f "$rel")"
        if [[ "$rel_real" == "$active_real" || "$rel_real" == "$prev_real" ]]; then
            log_info "Retención: protegiendo release crítica $rel"
            continue
        fi
        log_info "Retención: eliminando release antigua $rel"
        rm -rf "$rel"
        removed=$((removed + 1))
    done

    log_info "Retención finalizada: $removed release(s) antiguas eliminadas."
}

# --- Subcomando: deploy -------------------------------------------------------
cmd_deploy() {
    local ref="${1:-}"
    if [[ -z "$ref" ]]; then
        log_error "Debe especificar un commit, tag o rama. Ejemplo: $0 deploy origin/main"
        usage
        exit 1
    fi
    shift || true

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --keep)
                KEEP_RELEASES="${2:?Falta valor para --keep}"
                shift 2
                ;;
            --skip-fetch)
                SKIP_FETCH=1
                shift
                ;;
            *)
                log_error "Opción no reconocida: $1"
                usage
                exit 1
                ;;
        esac
    done

    init_logging
    acquire_lock
    log_info "=== INICIO DESPLIEGUE VISITA-PDV (ref solicitado: $ref) ==="
    preflight_deploy

    if [[ -L "$CURRENT_LINK" ]]; then
        PREVIOUS_TARGET="$(readlink -f "$CURRENT_LINK")"
        log_info "Release activa actual (punto de retorno): $PREVIOUS_TARGET"
    else
        log_warn "No existe enlace current previo (primer despliegue atómico)."
    fi

    if [[ "$SKIP_FETCH" -eq 0 ]]; then
        log_info "Actualizando referencias Git en $REPO_DIR..."
        git -C "$REPO_DIR" fetch --all --tags --prune
    fi

    local full_sha short_sha commit_subject
    if ! full_sha="$(git -C "$REPO_DIR" rev-parse --verify "${ref}^{commit}" 2>/dev/null)"; then
        log_error "No se pudo resolver la referencia Git '$ref' a un commit válido."
        exit 1
    fi
    short_sha="$(git -C "$REPO_DIR" rev-parse --short=7 "$full_sha")"
    commit_subject="$(git -C "$REPO_DIR" log -1 --pretty=%s "$full_sha")"
    log_info "Commit resuelto: $full_sha ($short_sha) - $commit_subject"

    check_sql_changes "$full_sha"

    local release_id
    release_id="$(date +%Y%m%d_%H%M%S)_${short_sha}"
    NEW_RELEASE_DIR="$RELEASES_DIR/$release_id"

    if [[ -e "$NEW_RELEASE_DIR" ]]; then
        log_error "El directorio de release ya existe: $NEW_RELEASE_DIR (no se reutilizan releases)."
        exit 1
    fi

    mkdir -p "$NEW_RELEASE_DIR/api" "$NEW_RELEASE_DIR/admin"
    mkdir -p "$SHARED_DIR/logs/api"

    BUILD_SRC_DIR="$(mktemp -d "$BASE_DIR/.build_src_${release_id}_XXXXXX")"
    log_info "Exportando árbol limpio del commit $short_sha en $BUILD_SRC_DIR..."
    git -C "$REPO_DIR" archive "$full_sha" | tar -x -C "$BUILD_SRC_DIR"

    if [[ ! -f "$BUILD_SRC_DIR/$API_CSPROJ" || ! -f "$BUILD_SRC_DIR/$ADMIN_CSPROJ" ]]; then
        log_error "No se encontraron los proyectos .csproj esperados en el commit $full_sha."
        exit 1
    fi

    log_info "Restaurando y compilando VisitaPDV.API (Release)..."
    dotnet publish "$BUILD_SRC_DIR/$API_CSPROJ" \
        -c Release \
        -o "$NEW_RELEASE_DIR/api" \
        --disable-build-servers \
        --nologo 9>&- >> "$LOG_FILE" 2>&1

    log_info "Restaurando y compilando VisitaPDV.Admin (Release)..."
    dotnet publish "$BUILD_SRC_DIR/$ADMIN_CSPROJ" \
        -c Release \
        -o "$NEW_RELEASE_DIR/admin" \
        --disable-build-servers \
        --nologo 9>&- >> "$LOG_FILE" 2>&1

    if [[ ! -f "$NEW_RELEASE_DIR/api/VisitaPDV.API.dll" || ! -f "$NEW_RELEASE_DIR/admin/VisitaPDV.Admin.dll" ]]; then
        log_error "Artefactos publicados incompletos en $NEW_RELEASE_DIR."
        exit 1
    fi

    # Enlazar configuración y logs persistentes desde shared/ (sin secretos en Git)
    ln -sfn "$SHARED_DIR/appsettings.Production.json" "$NEW_RELEASE_DIR/api/appsettings.Production.json"
    rm -rf "$NEW_RELEASE_DIR/api/logs"
    ln -sfn "$SHARED_DIR/logs/api" "$NEW_RELEASE_DIR/api/logs"

    if [[ -f "$SHARED_DIR/appsettings.Admin.Production.json" ]]; then
        ln -sfn "$SHARED_DIR/appsettings.Admin.Production.json" "$NEW_RELEASE_DIR/admin/appsettings.Production.json"
    fi

    # Registrar metadatos de release (sin secretos)
    cat > "$NEW_RELEASE_DIR/RELEASE_INFO.txt" <<EOF
RELEASE_ID=$release_id
REF_SOLICITADO=$ref
COMMIT_SHA=$full_sha
COMMIT_SHORT=$short_sha
COMMIT_SUBJECT=$commit_subject
DEPLOYED_AT_UTC=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
DEPLOYED_BY=$(whoami)
DOTNET_VERSION=$(dotnet --version)
PREVIOUS_RELEASE=${PREVIOUS_TARGET:-none}
EOF

    # Activar atómicamente
    switch_current_atomic "$NEW_RELEASE_DIR"
    ACTIVATED=1

    # Reiniciar servicios y validar salud (con rollback automático ante fallo)
    if ! restart_services || ! verify_runtime_health; then
        log_error "Falló la verificación post-despliegue para $release_id."
        if [[ -n "$PREVIOUS_TARGET" && -d "$PREVIOUS_TARGET" ]]; then
            log_warn "Iniciando ROLLBACK AUTOMÁTICO hacia: $PREVIOUS_TARGET"
            switch_current_atomic "$PREVIOUS_TARGET"
            restart_services
            if verify_runtime_health; then
                log_warn "Rollback automático completado: servicios restaurados en $PREVIOUS_TARGET."
            else
                log_error "CRÍTICO: también falló la verificación tras rollback automático. Revisa journalctl inmediatamente."
            fi
        else
            log_error "No existe release previa registrada para rollback automático."
        fi
        exit 1
    fi

    prune_old_releases

    log_info "=== DESPLIEGUE EXITOSO ==="
    log_info "Release activa: $release_id"
    log_info "Commit:         $full_sha ($commit_subject)"
    log_info "Bitácora:       $LOG_FILE"
}

# --- Subcomando: rollback -----------------------------------------------------
cmd_rollback() {
    local requested_release="${1:-}"

    init_logging
    acquire_lock
    preflight_common
    log_info "=== INICIO ROLLBACK VISITA-PDV ==="

    local active_real=""
    if [[ -L "$CURRENT_LINK" ]]; then
        active_real="$(readlink -f "$CURRENT_LINK")"
        log_info "Release activa actual: $active_real"
    fi

    local target_dir=""
    if [[ -n "$requested_release" ]]; then
        target_dir="$RELEASES_DIR/$requested_release"
        if [[ ! -d "$target_dir" ]]; then
            log_error "No existe la release solicitada: $target_dir"
            exit 1
        fi
    else
        # 1) Intentar PREVIOUS_RELEASE de RELEASE_INFO.txt si es válida
        if [[ -n "$active_real" && -f "$active_real/RELEASE_INFO.txt" ]]; then
            local recorded_prev
            recorded_prev="$(awk -F= '$1=="PREVIOUS_RELEASE"{print $2}' "$active_real/RELEASE_INFO.txt" || true)"
            if [[ -n "$recorded_prev" && "$recorded_prev" != "none" && -d "$recorded_prev" && "$(readlink -f "$recorded_prev")" != "$active_real" ]]; then
                target_dir="$recorded_prev"
            fi
        fi

        # 2) Fallback: release más reciente distinta a la activa
        if [[ -z "$target_dir" ]]; then
            mapfile -t candidates < <(find "$RELEASES_DIR" -mindepth 1 -maxdepth 1 -type d -printf "%T@ %p\n" | sort -rn | awk '{print $2}')
            for c in "${candidates[@]}"; do
                if [[ "$(readlink -f "$c")" != "$active_real" ]]; then
                    target_dir="$c"
                    break
                fi
            done
        fi
    fi

    if [[ -z "$target_dir" || ! -d "$target_dir" ]]; then
        log_error "No se encontró ninguna release anterior disponible para rollback."
        exit 1
    fi

    if [[ -n "$active_real" && "$(readlink -f "$target_dir")" == "$active_real" ]]; then
        log_warn "La release destino ya es la release activa: $target_dir"
        exit 0
    fi

    log_warn "Nota: el rollback de código NO revierte cambios en la base de datos PostgreSQL."
    switch_current_atomic "$target_dir"
    restart_services

    if ! verify_runtime_health; then
        log_error "Rollback activado hacia $target_dir, pero falló el health check. Revisa journalctl."
        exit 1
    fi

    log_info "=== ROLLBACK EXITOSO ==="
    log_info "Release activa: $(readlink -f "$CURRENT_LINK")"
    log_info "Bitácora:       $LOG_FILE"
}

# --- Subcomando: status -------------------------------------------------------
cmd_status() {
    echo "=== Estado de VisitaPDV ($BASE_DIR) ==="
    if [[ -L "$CURRENT_LINK" ]]; then
        local active
        active="$(readlink -f "$CURRENT_LINK")"
        echo "Release activa: $active"
        if [[ -f "$active/RELEASE_INFO.txt" ]]; then
            echo "--- RELEASE_INFO ---"
            cat "$active/RELEASE_INFO.txt"
        fi
    elif [[ -d "$CURRENT_LINK" ]]; then
        echo "ADVERTENCIA: $CURRENT_LINK es un directorio plano (no symlink)."
    else
        echo "Release activa: (ninguna)"
    fi

    echo "--- Releases disponibles ---"
    if [[ -d "$RELEASES_DIR" ]]; then
        find "$RELEASES_DIR" -mindepth 1 -maxdepth 1 -type d -printf "%TY-%Tm-%Td %TH:%TM  %f\n" | sort -r
    fi

    echo "--- Servicios systemd ---"
    systemctl is-active "$API_SERVICE" "$ADMIN_SERVICE" || true
}

# --- Entrada principal --------------------------------------------------------
main() {
    local subcmd="${1:-}"
    case "$subcmd" in
        deploy)
            shift
            cmd_deploy "$@"
            ;;
        rollback)
            shift
            cmd_rollback "$@"
            ;;
        status)
            cmd_status
            ;;
        -h|--help|"")
            usage
            exit 0
            ;;
        *)
            echo "Subcomando no válido: $subcmd" >&2
            usage
            exit 1
            ;;
    esac
}

main "$@"
