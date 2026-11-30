#!/usr/bin/env bash
# Arrête le projet Casablanca Ambulance Dispatch.
# Ne supprime ni conteneur, ni volume, ni donnée : uniquement docker stop.
#
# Usage : bash stop.sh
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

LOG_DIR="$ROOT_DIR/logs"
FRONTEND_PORT="${FRONTEND_PORT:-5173}"

SPARK_CONTAINER="spark-ambulances"
CONTAINERS=(
    "api-ambulances"
    "spark-ambulances"
    "kafka-ambulances"
    "postgis-ambulances"
    "pgadmin-ambulances"
)

info() { printf '[INFO] %s\n' "$*"; }
ok()   { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[ATTN] %s\n' "$*" >&2; }
step() { printf '\n=== %s ===\n' "$*"; }

container_exists()  { docker inspect "$1" >/dev/null 2>&1; }
container_running() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" = "true" ]; }

read_pid_file() {
    local file="$1" pid
    [ -f "$file" ] || return 1
    pid=$(tr -dc '0-9' < "$file")
    [ -n "$pid" ] || return 1
    printf '%s\n' "$pid"
}

stop_pid() {
    local label="$1" pid="$2" i
    if ! kill -0 "$pid" 2>/dev/null; then
        ok "$label déjà arrêté (PID $pid)."
        return 0
    fi
    info "Arrêt de $label (PID $pid)..."
    kill -TERM "$pid" 2>/dev/null || true
    for i in $(seq 1 40); do
        if ! kill -0 "$pid" 2>/dev/null; then
            ok "$label arrêté."
            return 0
        fi
        sleep 0.25
    done
    warn "$label ne répond pas au SIGTERM : envoi de SIGKILL (PID $pid)."
    kill -KILL "$pid" 2>/dev/null || true
    sleep 0.5
    if kill -0 "$pid" 2>/dev/null; then
        warn "Impossible d'arrêter $label (PID $pid)."
        return 1
    fi
    ok "$label arrêté."
}

pid_is_simulator() {
    local pid="$1"
    kill -0 "$pid" 2>/dev/null || return 1
    tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q 'simulateur\.py'
}

pid_is_frontend() {
    local pid="$1" cmd cwd
    kill -0 "$pid" 2>/dev/null || return 1
    cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
    cwd=$(readlink "/proc/$pid/cwd" 2>/dev/null || true)
    [[ "$cmd" =~ (vite|npm) ]] && [[ "$cwd" == "$ROOT_DIR/frontend"* ]]
}

stop_simulator() {
    local pid pids extra p
    pids=""
    pid=$(read_pid_file "$LOG_DIR/simulateur.pid" || true)
    if [ -n "$pid" ] && pid_is_simulator "$pid"; then
        pids="$pid"
    fi
    extra=$(pgrep -f "[s]imulateur/simulateur.py" 2>/dev/null || true)
    pids=$(printf '%s\n%s\n' "$pids" "$extra" | awk 'NF' | sort -u)
    if [ -z "$pids" ]; then
        ok "Simulateur déjà arrêté."
        return 0
    fi
    for p in $pids; do
        [ -n "$p" ] && stop_pid "simulateur" "$p" || true
    done
}

stop_frontend() {
    local pid pids p
    pids=""
    pid=$(read_pid_file "$LOG_DIR/frontend.pid" || true)
    if [ -n "$pid" ] && pid_is_frontend "$pid"; then
        pids="$pid"
    fi
    local port_pids
    port_pids=$(lsof -tiTCP:"$FRONTEND_PORT" -sTCP:LISTEN 2>/dev/null || true)
    pids=$(printf '%s\n%s\n' "$pids" "$port_pids" | awk 'NF' | sort -u)
    if [ -z "$pids" ]; then
        ok "Frontend déjà arrêté."
        return 0
    fi
    for p in $pids; do
        [ -n "$p" ] && stop_pid "frontend" "$p" || true
    done

    # Le lanceur npm peut rester après l'arrêt de Vite : on le termine aussi.
    pid=$(read_pid_file "$LOG_DIR/frontend.pid" || true)
    if [ -n "$pid" ] && pid_is_frontend "$pid"; then
        stop_pid "lanceur npm du frontend" "$pid" || true
    fi

    if [ -n "$(lsof -tiTCP:"$FRONTEND_PORT" -sTCP:LISTEN 2>/dev/null || true)" ]; then
        warn "Le port $FRONTEND_PORT est encore occupé après l'arrêt du frontend."
        return 1
    fi
    ok "Aucun processus Vite orphelin sur le port $FRONTEND_PORT."
}

spark_job_pids() {
    docker exec "$SPARK_CONTAINER" sh -c \
        "ps -eo pid=,args= | awk '/[j]ob_ambulances[.]py/ {print \$1}'" \
        2>/dev/null | tr -d '\r' | awk 'NF' || true
}

stop_spark_job() {
    local pids p i remaining
    pids=$(spark_job_pids)
    if [ -z "$pids" ]; then
        ok "Job Spark déjà arrêté."
        return 0
    fi
    info "Arrêt du job Spark (PID: $(echo "$pids" | tr '\n' ' '))..."
    for p in $pids; do
        docker exec "$SPARK_CONTAINER" kill -TERM "$p" 2>/dev/null || true
    done
    for i in $(seq 1 40); do
        [ -z "$(spark_job_pids)" ] && break
        sleep 0.5
    done
    remaining=$(spark_job_pids)
    if [ -n "$remaining" ]; then
        warn "Job Spark encore présent : SIGKILL."
        for p in $remaining; do
            docker exec "$SPARK_CONTAINER" kill -KILL "$p" 2>/dev/null || true
        done
        sleep 1
    fi
    if [ -n "$(spark_job_pids)" ]; then
        warn "Impossible d'arrêter proprement le job Spark."
        return 1
    fi
    ok "Job Spark arrêté."
}

stop_container() {
    local name="$1"
    if ! container_exists "$name"; then
        ok "$name absent (rien à arrêter)."
        return 0
    fi
    if ! container_running "$name"; then
        ok "$name déjà arrêté."
        return 0
    fi
    info "Arrêt de $name (docker stop, sans suppression)..."
    docker stop --time 20 "$name" >/dev/null || {
        warn "Échec de docker stop $name."
        return 1
    }
    ok "$name arrêté."
}

main() {
    local errors=0 name

    step "1/5 Simulateur"
    stop_simulator || errors=$((errors + 1))

    step "2/5 Frontend"
    stop_frontend || errors=$((errors + 1))

    step "3/5 Job Spark"
    stop_spark_job || errors=$((errors + 1))

    step "4/5 Conteneurs (données et volumes conservés)"
    for name in "${CONTAINERS[@]}"; do
        stop_container "$name" || errors=$((errors + 1))
    done

    step "5/5 Vérifications"
    if pgrep -f "[s]imulateur/simulateur.py" >/dev/null 2>&1; then
        warn "Un processus simulateur est encore présent."
        errors=$((errors + 1))
    else
        ok "Aucun simulateur restant."
    fi
    if [ -n "$(lsof -tiTCP:"$FRONTEND_PORT" -sTCP:LISTEN 2>/dev/null || true)" ]; then
        warn "Le port $FRONTEND_PORT est encore occupé."
        errors=$((errors + 1))
    else
        ok "Aucun frontend restant sur le port $FRONTEND_PORT."
    fi
    if [ -n "$(spark_job_pids)" ]; then
        warn "Un job Spark est encore présent."
        errors=$((errors + 1))
    else
        ok "Aucun job Spark restant."
    fi
    ok "Volumes conservés : $(docker volume ls --format '{{.Name}}' | grep -E 'pgdata_ambulances|spark_checkpoints' | tr '\n' ' ')"

    if (( errors > 0 )); then
        warn "$errors problème(s) pendant l'arrêt."
        exit 1
    fi
    printf '\nProjet arrêté. Aucun conteneur, volume ou fichier de données supprimé.\n'
    printf 'Redémarrer avec : bash start.sh\n'
}

main "$@"
