#!/usr/bin/env bash
# Affiche l'état des briques du projet et deux mesures des compteurs.
# Usage : bash status.sh
# Code de sortie : 0 si toutes les briques essentielles répondent, 1 sinon.
set -uo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

LOG_DIR="$ROOT_DIR/logs"
FRONTEND_PORT="${FRONTEND_PORT:-5173}"
API_URL="${API_URL:-http://localhost:8000}"

POSTGIS_CONTAINER="postgis-ambulances"
KAFKA_CONTAINER="kafka-ambulances"
PGADMIN_CONTAINER="pgadmin-ambulances"
SPARK_CONTAINER="spark-ambulances"
API_CONTAINER="api-ambulances"
KAFKA_BIN="/opt/kafka/bin/kafka-topics.sh"

PG_USER=""
PG_DB=""
PROBLEMS=0

section() { printf '\n=== %s ===\n' "$*"; }
ok()      { printf '  [ OK ] %s\n' "$*"; }
warn()    { printf '  [ATTN] %s\n' "$*"; }
bad()     { printf '  [FAIL] %s\n' "$*"; PROBLEMS=$((PROBLEMS + 1)); }

container_exists()  { docker inspect "$1" >/dev/null 2>&1; }
container_running() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" = "true" ]; }

read_pid_file() {
    local file="$1" pid
    [ -f "$file" ] || return 1
    pid=$(tr -dc '0-9' < "$file")
    [ -n "$pid" ] || return 1
    printf '%s\n' "$pid"
}

pid_is_simulator() {
    local pid="$1"
    kill -0 "$pid" 2>/dev/null || return 1
    tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q 'simulateur\.py'
}

simulator_pids() {
    pgrep -f "[s]imulateur/simulateur.py" 2>/dev/null || true
}

frontend_port_pids() {
    lsof -tiTCP:"$FRONTEND_PORT" -sTCP:LISTEN 2>/dev/null || true
}

spark_job_pids() {
    docker exec "$SPARK_CONTAINER" sh -c \
        "ps -eo pid=,args= | awk '/[j]ob_ambulances[.]py/ {print \$1}'" \
        2>/dev/null | tr -d '\r' | awk 'NF' || true
}

container_line() {
    local name="$1" required="$2"
    if ! container_exists "$name"; then
        if [ "$required" = "oui" ]; then bad "$name : absent"; else warn "$name : absent (optionnel)"; fi
        return
    fi
    local state
    state=$(docker inspect -f '{{.State.Status}}' "$name" 2>/dev/null || echo inconnu)
    if [ "$state" = "running" ]; then
        ok "$name : running"
    else
        if [ "$required" = "oui" ]; then bad "$name : $state"; else warn "$name : $state (optionnel)"; fi
    fi
}

api_health() {
    curl -fsS --max-time 3 "$API_URL/health" 2>/dev/null || true
}

api_stats() {
    curl -fsS --max-time 3 "$API_URL/stats" 2>/dev/null || true
}

db_counts() {
    if ! container_running "$POSTGIS_CONTAINER"; then
        return 1
    fi
    docker exec "$POSTGIS_CONTAINER" psql -U "$PG_USER" -d "$PG_DB" -F '|' -Atc \
        "SELECT (SELECT count(*) FROM positions_ambulances),
                (SELECT count(*) FROM incidents),
                (SELECT count(*) FROM affectations);" \
        2>/dev/null | tr -d '\r'
}

show_stats() {
    local stats="$1"
    if [ -z "$stats" ]; then
        warn " /stats indisponible"
        return
    fi
    if command -v jq >/dev/null 2>&1; then
        echo "$stats" | jq -r \
            '"  libres=\(.libres) occupees=\(.occupees) incidents=\(.incidents) affectations=\(.affectations) positions=\(.positions) communes=\(.communes) hopitaux=\(.hopitaux)"' \
            2>/dev/null || printf '  %s\n' "$stats"
    else
        printf '  %s\n' "$stats"
    fi
}

show_counts() {
    local counts="$1" label="$2"
    if [ -z "$counts" ]; then
        warn "$label : compteurs indisponibles"
        return
    fi
    IFS='|' read -r positions incidents affectations <<< "$counts"
    printf '  %s : positions=%s incidents=%s affectations=%s\n' \
        "$label" "$positions" "$incidents" "$affectations"
}

delta() {
    local before="$1" after="$2" label="$3"
    if [[ "$before" =~ ^[0-9]+$ && "$after" =~ ^[0-9]+$ ]]; then
        printf '  %-13s : %s -> %s (%+d)\n' "$label" "$before" "$after" "$((after - before))"
    fi
}

main() {
    section "Conteneurs"
    container_line "$POSTGIS_CONTAINER" oui
    container_line "$KAFKA_CONTAINER" oui
    container_line "$SPARK_CONTAINER" oui
    container_line "$API_CONTAINER" oui
    container_line "$PGADMIN_CONTAINER" non

    if container_running "$POSTGIS_CONTAINER"; then
        PG_USER=$(docker exec "$POSTGIS_CONTAINER" printenv POSTGRES_USER 2>/dev/null || true)
        PG_DB=$(docker exec "$POSTGIS_CONTAINER" printenv POSTGRES_DB 2>/dev/null || true)
    fi
    PG_USER="${PG_USER:-postgres}"
    PG_DB="${PG_DB:-ambulances_casablanca}"

    section "Kafka"
    if container_running "$KAFKA_CONTAINER"; then
        local topics
        topics=$(docker exec "$KAFKA_CONTAINER" "$KAFKA_BIN" \
            --bootstrap-server localhost:9092 --list 2>/dev/null | tr -d '\r' || true)
        if printf '%s\n' "$topics" | grep -qx "positions_ambulances" &&
           printf '%s\n' "$topics" | grep -qx "incidents"; then
            ok "topics positions_ambulances et incidents présents"
        else
            bad "topics Kafka manquants"
        fi
    else
        bad "Kafka arrêté : topics non vérifiables"
    fi

    section "Processus"
    local pids
    pids=$(spark_job_pids)
    if [ -n "$pids" ]; then
        ok "job Spark : PID $(echo "$pids" | tr '\n' ' ')"
    else
        bad "job Spark : aucun processus"
    fi

    pids=$(simulator_pids)
    if [ -n "$pids" ]; then
        ok "simulateur : PID $(echo "$pids" | tr '\n' ' ')"
    else
        local sim_pid
        sim_pid=$(read_pid_file "$LOG_DIR/simulateur.pid" || true)
        if [ -n "$sim_pid" ] && pid_is_simulator "$sim_pid"; then
            ok "simulateur : PID $sim_pid"
        else
            bad "simulateur : aucun processus"
        fi
    fi

    pids=$(frontend_port_pids)
    if [ -n "$pids" ]; then
        ok "frontend : PID $(echo "$pids" | tr '\n' ' ') sur le port $FRONTEND_PORT"
    else
        bad "frontend : aucune écoute sur le port $FRONTEND_PORT"
    fi

    section "API"
    local health stats
    health=$(api_health)
    if [ -n "$health" ]; then
        ok "GET $API_URL/health répond"
        if command -v jq >/dev/null 2>&1; then
            echo "$health" | jq -r '"  statut=\(.statut) base=\(.base) postgres=\(.postgres)"' 2>/dev/null || true
        fi
    else
        bad "GET $API_URL/health ne répond pas"
    fi
    stats=$(api_stats)
    show_stats "$stats"

    section "Compteurs (deux mesures espacées de 4 s)"
    local m1 m2 p1 i1 a1 p2 i2 a2
    m1=$(db_counts || true)
    show_counts "$m1" "mesure 1"
    printf '  attente de 4 secondes...\n'
    sleep 4
    m2=$(db_counts || true)
    show_counts "$m2" "mesure 2"

    if [ -n "$m1" ] && [ -n "$m2" ]; then
        IFS='|' read -r p1 i1 a1 <<< "$m1"
        IFS='|' read -r p2 i2 a2 <<< "$m2"
        delta "$p1" "$p2" "positions"
        delta "$i1" "$i2" "incidents"
        delta "$a1" "$a2" "affectations"
        if [ "$p1" = "$p2" ] && [ "$i1" = "$i2" ] && [ "$a1" = "$a2" ]; then
            warn "compteurs stables : le simulateur ou le job Spark ne produit peut-être plus."
        fi
    fi

    section "Résumé"
    if (( PROBLEMS == 0 )); then
        printf '  Tout est opérationnel.\n'
        printf '  Carte         : http://localhost:%s\n' "$FRONTEND_PORT"
        printf '  API           : %s\n' "$API_URL"
        printf '  Documentation : %s/docs\n' "$API_URL"
        exit 0
    fi
    printf '  %d problème(s) détecté(s). Voir les lignes [FAIL] ci-dessus.\n' "$PROBLEMS"
    exit 1
}

main "$@"
