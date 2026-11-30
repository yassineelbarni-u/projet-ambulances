#!/usr/bin/env bash
# Démarre tout le projet Casablanca Ambulance Dispatch.
# Idempotent : relancer le script ne crée pas de doublon de simulateur,
# de frontend ni de job Spark.
#
# Usage : bash start.sh
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

LOG_DIR="$ROOT_DIR/logs"
mkdir -p "$LOG_DIR"

POSTGIS_CONTAINER="postgis-ambulances"
KAFKA_CONTAINER="kafka-ambulances"
PGADMIN_CONTAINER="pgadmin-ambulances"
API_CONTAINER="api-ambulances"
SPARK_CONTAINER="spark-ambulances"
FRONTEND_PORT="${FRONTEND_PORT:-5173}"
API_URL="${API_URL:-http://localhost:8000}"
KAFKA_BIN="/opt/kafka/bin/kafka-topics.sh"
TOPICS=("positions_ambulances" "incidents")

PG_USER=""
PG_DB=""

info() { printf '[INFO] %s\n' "$*"; }
ok()   { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[ATTN] %s\n' "$*" >&2; }
fail() { printf '[ERREUR] %s\n' "$*" >&2; exit 1; }
step() { printf '\n=== %s ===\n' "$*"; }

container_exists()  { docker inspect "$1" >/dev/null 2>&1; }
container_running() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" = "true" ]; }

start_container() {
    local name="$1" service="$2"
    if container_running "$name"; then
        ok "$name déjà démarré."
        return 0
    fi
    if container_exists "$name"; then
        info "Démarrage de $name..."
        docker start "$name" >/dev/null || fail "Impossible de démarrer $name."
        ok "$name démarré."
    else
        info "Conteneur $name absent : création via docker compose ($service)..."
        docker compose up -d "$service" || fail "Création de $name impossible (docker compose up -d $service)."
        ok "$name créé et démarré."
    fi
}

wait_postgis() {
    local deadline=$((SECONDS + 90))
    info "Attente de PostGIS (max 90 s)..."
    while (( SECONDS < deadline )); do
        if docker exec "$POSTGIS_CONTAINER" sh -c \
            'pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB"' >/dev/null 2>&1; then
            ok "PostGIS est prêt."
            return 0
        fi
        sleep 1
    done
    docker logs --tail 30 "$POSTGIS_CONTAINER" >&2 2>/dev/null || true
    fail "PostGIS ne répond pas après 90 s."
}

wait_kafka() {
    local deadline=$((SECONDS + 90))
    info "Attente de Kafka (max 90 s)..."
    while (( SECONDS < deadline )); do
        if docker exec "$KAFKA_CONTAINER" "$KAFKA_BIN" \
            --bootstrap-server localhost:9092 --list >/dev/null 2>&1; then
            ok "Kafka est prêt."
            return 0
        fi
        sleep 1
    done
    docker logs --tail 30 "$KAFKA_CONTAINER" >&2 2>/dev/null || true
    fail "Kafka ne répond pas après 90 s."
}

ensure_topic() {
    local topic="$1"
    if docker exec "$KAFKA_CONTAINER" "$KAFKA_BIN" \
        --bootstrap-server localhost:9092 --list 2>/dev/null | tr -d '\r' | grep -qx "$topic"; then
        ok "Topic Kafka $topic présent."
        return 0
    fi
    info "Création du topic Kafka $topic..."
    docker exec "$KAFKA_CONTAINER" "$KAFKA_BIN" \
        --bootstrap-server localhost:9092 \
        --create --if-not-exists --topic "$topic" \
        --partitions 1 --replication-factor 1 >/dev/null \
        || fail "Création du topic $topic impossible."
    ok "Topic Kafka $topic créé."
}

check_schema() {
    local present
    present=$(docker exec "$POSTGIS_CONTAINER" \
        psql -U "$PG_USER" -d "$PG_DB" -tAc \
        "SELECT count(*) FROM information_schema.tables
          WHERE table_schema='public' AND table_name='ambulances';" \
        2>/dev/null | tr -d '[:space:]') || present="0"
    if [ "$present" != "1" ]; then
        fail "Le schéma applicatif est absent de la base $PG_DB.
       Sur une machine neuve, appliquer d'abord :
         docker exec -i $POSTGIS_CONTAINER psql -U $PG_USER -d $PG_DB < sql/schema.sql
         docker exec -i $POSTGIS_CONTAINER psql -U $PG_USER -d $PG_DB < sql/donnees_reelles.sql
       Voir la section « Machine neuve » du README."
    fi
    ok "Schéma applicatif présent (table ambulances)."
}

wait_api() {
    local deadline=$((SECONDS + 90))
    info "Attente de l'API sur $API_URL/health (max 90 s)..."
    while (( SECONDS < deadline )); do
        if curl -fsS --max-time 3 "$API_URL/health" >/dev/null 2>&1; then
            ok "API disponible."
            return 0
        fi
        sleep 1
    done
    docker logs --tail 40 "$API_CONTAINER" >&2 2>/dev/null || true
    fail "L'API ne répond pas après 90 s."
}

spark_job_pids() {
    docker exec "$SPARK_CONTAINER" sh -c \
        "ps -eo pid=,args= | awk '/[j]ob_ambulances[.]py/ {print \$1}'" \
        2>/dev/null | tr -d '\r' | awk 'NF' || true
}

launch_spark_job() {
    local pids i
    pids=$(spark_job_pids)
    if [ -n "$pids" ]; then
        ok "Job Spark déjà en cours (PID: $(echo "$pids" | tr '\n' ' '))."
        return 0
    fi
    info "Lancement du job Spark..."
    docker exec -d "$SPARK_CONTAINER" sh -c \
        '/opt/spark/bin/spark-submit --master "local[2]" /opt/job/job_ambulances.py > /tmp/job.log 2>&1' \
        || fail "Impossible de lancer spark-submit."
    for i in $(seq 1 30); do
        pids=$(spark_job_pids)
        [ -n "$pids" ] && break
        sleep 1
    done
    if [ -z "$pids" ]; then
        warn "Le job Spark n'apparaît pas. Dernières lignes de /tmp/job.log :"
        docker exec "$SPARK_CONTAINER" tail -n 40 /tmp/job.log >&2 2>/dev/null || true
        fail "Job Spark non démarré."
    fi
    info "Job Spark lancé (PID: $(echo "$pids" | tr '\n' ' ')), attente du streaming (max 120 s)..."
    for i in $(seq 1 60); do
        if docker exec "$SPARK_CONTAINER" grep -q 'Job demarre' /tmp/job.log 2>/dev/null; then
            ok "Job Spark en streaming."
            return 0
        fi
        if [ -z "$(spark_job_pids)" ]; then
            warn "Le job Spark s'est arrêté pendant le démarrage. Dernières lignes :"
            docker exec "$SPARK_CONTAINER" tail -n 40 /tmp/job.log >&2 2>/dev/null || true
            fail "Job Spark arrêté avant le streaming."
        fi
        sleep 2
    done
    warn "Le streaming Spark ne démarre pas. Dernières lignes :"
    docker exec "$SPARK_CONTAINER" tail -n 60 /tmp/job.log >&2 2>/dev/null || true
    fail "Job Spark non prêt après 120 s."
}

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

start_simulator() {
    local pid existing actual
    pid=$(read_pid_file "$LOG_DIR/simulateur.pid" || true)
    if [ -n "$pid" ] && pid_is_simulator "$pid"; then
        ok "Simulateur déjà en cours (PID $pid)."
        return 0
    fi
    existing=$(simulator_pids | head -n 1 || true)
    if [ -n "$existing" ]; then
        echo "$existing" > "$LOG_DIR/simulateur.pid"
        ok "Simulateur déjà en cours (PID $existing), PID enregistré."
        return 0
    fi
    [ -x "$ROOT_DIR/simulateur/venv/bin/python" ] \
        || fail "Environnement virtuel du simulateur absent.
       Réparer avec :
         cd simulateur
         python3 -m venv venv
         venv/bin/pip install -r requirements.txt"
    info "Lancement du simulateur..."
    if command -v setsid >/dev/null 2>&1; then
        setsid "$ROOT_DIR/simulateur/venv/bin/python" -u "$ROOT_DIR/simulateur/simulateur.py" \
            > "$LOG_DIR/simulateur.log" 2>&1 < /dev/null &
    else
        nohup "$ROOT_DIR/simulateur/venv/bin/python" -u "$ROOT_DIR/simulateur/simulateur.py" \
            > "$LOG_DIR/simulateur.log" 2>&1 < /dev/null &
    fi
    pid=$!
    echo "$pid" > "$LOG_DIR/simulateur.pid"
    sleep 2
    if ! pid_is_simulator "$pid"; then
        actual=$(simulator_pids | head -n 1 || true)
        if [ -n "$actual" ]; then
            pid="$actual"
            echo "$pid" > "$LOG_DIR/simulateur.pid"
        fi
    fi
    if ! pid_is_simulator "$pid"; then
        tail -n 40 "$LOG_DIR/simulateur.log" >&2 2>/dev/null || true
        fail "Le simulateur n'a pas démarré (voir logs/simulateur.log)."
    fi
    ok "Simulateur lancé (PID $pid, log logs/simulateur.log)."
}

frontend_port_pids() {
    lsof -tiTCP:"$FRONTEND_PORT" -sTCP:LISTEN 2>/dev/null || true
}

pid_is_frontend() {
    local pid="$1" cmd cwd
    kill -0 "$pid" 2>/dev/null || return 1
    cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
    cwd=$(readlink "/proc/$pid/cwd" 2>/dev/null || true)
    [[ "$cmd" =~ (vite|npm) ]] && [[ "$cwd" == "$ROOT_DIR/frontend"* ]]
}

start_frontend() {
    local pids i pid
    pids=$(frontend_port_pids)
    if [ -n "$pids" ]; then
        for pid in $pids; do
            if ! pid_is_frontend "$pid"; then
                fail "Le port $FRONTEND_PORT est occupé par un autre processus (PID $pid)."
            fi
        done
        ok "Frontend déjà en écoute sur http://localhost:$FRONTEND_PORT (PID: $(echo "$pids" | tr '\n' ' '))."
        return 0
    fi
    if [ ! -d "$ROOT_DIR/frontend/node_modules" ]; then
        info "node_modules absent : installation des dépendances (npm install)..."
        ( cd "$ROOT_DIR/frontend" && npm install ) || fail "npm install a échoué."
        ok "Dépendances frontend installées."
    fi
    info "Lancement du frontend..."
    (
        cd "$ROOT_DIR/frontend" || exit 1
        if command -v setsid >/dev/null 2>&1; then
            setsid npm run dev -- --host 127.0.0.1 --port "$FRONTEND_PORT" --strictPort \
                > "$LOG_DIR/frontend.log" 2>&1 < /dev/null &
        else
            nohup npm run dev -- --host 127.0.0.1 --port "$FRONTEND_PORT" --strictPort \
                > "$LOG_DIR/frontend.log" 2>&1 < /dev/null &
        fi
        echo $! > "$LOG_DIR/frontend.pid"
    )
    for i in $(seq 1 60); do
        [ -n "$(frontend_port_pids)" ] && break
        sleep 1
    done
    if [ -z "$(frontend_port_pids)" ]; then
        tail -n 40 "$LOG_DIR/frontend.log" >&2 2>/dev/null || true
        fail "Le frontend ne répond pas (voir logs/frontend.log)."
    fi
    ok "Frontend en écoute sur http://localhost:$FRONTEND_PORT (log logs/frontend.log)."
}

final_verify() {
    step "7/7 Vérifications finales"
    local errors=0 pids

    if curl -fsS --max-time 3 "$API_URL/health" >/dev/null 2>&1; then
        ok "API : $API_URL/health"
    else
        warn "API : pas de réponse sur $API_URL/health"
        errors=$((errors + 1))
    fi

    if [ -n "$(frontend_port_pids)" ]; then
        ok "Carte : http://localhost:$FRONTEND_PORT"
    else
        warn "Carte : aucune écoute sur le port $FRONTEND_PORT"
        errors=$((errors + 1))
    fi

    pids=$(spark_job_pids)
    if [ -n "$pids" ]; then
        ok "Job Spark : PID $(echo "$pids" | tr '\n' ' ')"
    else
        warn "Job Spark : aucun processus"
        errors=$((errors + 1))
    fi

    if [ -n "$(simulator_pids)" ]; then
        ok "Simulateur : PID $(simulator_pids | tr '\n' ' ')"
    else
        warn "Simulateur : aucun processus"
        errors=$((errors + 1))
    fi

    if (( errors > 0 )); then
        fail "$errors brique(s) ne répondent pas. Voir logs/ et « bash status.sh »."
    fi

    cat <<EOF

Tout est démarré :
  - Carte            : http://localhost:$FRONTEND_PORT
  - API              : $API_URL
  - Documentation    : $API_URL/docs
  - pgAdmin          : http://localhost:5051
  - Logs             : $LOG_DIR/simulateur.log et $LOG_DIR/frontend.log
  - État             : bash status.sh
  - Arrêt            : bash stop.sh
EOF
}

main() {
    step "1/7 Prérequis"
    command -v docker >/dev/null 2>&1 || fail "Docker n'est pas installé."
    docker info >/dev/null 2>&1 || fail "Docker n'est pas démarré. Démarrer Docker puis relancer."
    command -v curl >/dev/null 2>&1 || fail "curl est nécessaire pour tester l'API."
    command -v lsof >/dev/null 2>&1 || fail "lsof est nécessaire pour vérifier le port $FRONTEND_PORT."
    [ -f "$ROOT_DIR/.env" ] || fail "Fichier .env absent. Copier .env.example vers .env puis renseigner les mots de passe."
    ok "Docker, curl, lsof et .env présents."

    step "2/7 Conteneurs de base (PostGIS, Kafka, pgAdmin)"
    start_container "$POSTGIS_CONTAINER" postgis
    start_container "$KAFKA_CONTAINER" kafka
    start_container "$PGADMIN_CONTAINER" pgadmin

    PG_USER=$(docker exec "$POSTGIS_CONTAINER" printenv POSTGRES_USER 2>/dev/null || true)
    PG_DB=$(docker exec "$POSTGIS_CONTAINER" printenv POSTGRES_DB 2>/dev/null || true)
    PG_USER="${PG_USER:-postgres}"
    PG_DB="${PG_DB:-ambulances_casablanca}"

    step "3/7 Attente de PostGIS, schéma et topics Kafka"
    wait_postgis
    check_schema
    wait_kafka
    local topic
    for topic in "${TOPICS[@]}"; do
        ensure_topic "$topic"
    done

    step "4/7 Services API et Spark"
    info "docker compose up -d api spark..."
    docker compose up -d api spark || fail "docker compose up -d api spark a échoué."
    ok "Conteneurs api-ambulances et spark-ambulances démarrés."
    wait_api

    step "5/7 Job Spark"
    launch_spark_job

    step "6/7 Simulateur et frontend"
    start_simulator
    start_frontend

    final_verify
}

main "$@"
