#!/usr/bin/env bash
# Usage : ./start.sh {up|down|clean|logs|status}
set -euo pipefail
cd "$(dirname "$0")"

VERT='\033[0;32m'
JAUNE='\033[1;33m'
ROUGE='\033[0;31m'
NC='\033[0m'

MOSQUITTO_IMAGE="eclipse-mosquitto:2.0.20"
ACTION="${1:-up}"

secret() {
    # Mot de passe aléatoire de 32 caractères
    LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32 || true
}

chemin_hote() {
    # Chemin compatible Windows (Git Bash) et Linux
    if command -v cygpath >/dev/null 2>&1; then cygpath -w "$(pwd)"; else pwd; fi
}

init_env() {
    if [ ! -f .env ]; then
        echo -e "${JAUNE}[INFO] .env absent : création avec des secrets aléatoires...${NC}"
        while IFS= read -r ligne || [ -n "$ligne" ]; do
            ligne="${ligne%$'\r'}" 
            if [[ "$ligne" =~ ^[A-Z_]+=$ ]]; then
                echo "${ligne}$(secret)"
            else
                echo "$ligne"
            fi
        done < .env.example > .env
        chmod 600 .env
    fi

    set -a
    # shellcheck disable=SC1091
    source .env
    set +a

    mkdir -p nodered/data mosquitto/config
    # Node-RED doit pouvoir écrire dans le dossier monté
    chmod a+rwX nodered/data 2>/dev/null || true

    # Fichier de mots de passe Mosquitto (hashés)
    echo -e "${VERT}[INFO] Génération du fichier de mots de passe Mosquitto (hashés)...${NC}"
    MSYS_NO_PATHCONV=1 docker run --rm \
        -e U1="$MQTT_USER_CAPTEUR" -e P1="$MQTT_PASS_CAPTEUR" \
        -e U2="$MQTT_USER_NODERED" -e P2="$MQTT_PASS_NODERED" \
        -v "$(chemin_hote)/mosquitto/config:/mosquitto/config" \
        --entrypoint sh "$MOSQUITTO_IMAGE" \
        -c 'rm -f /mosquitto/config/passwd &&
               touch /mosquitto/config/passwd &&
               mosquitto_passwd -b /mosquitto/config/passwd "$U1" "$P1" &&
               mosquitto_passwd -b /mosquitto/config/passwd "$U2" "$P2" &&
               chown mosquitto:mosquitto /mosquitto/config/passwd &&
               chmod 0700 /mosquitto/config/passwd'
}

case "$ACTION" in
    up)
        init_env
        echo -e "${VERT}[INFO] Construction et démarrage des services...${NC}"
        docker compose up -d --build --wait
        echo -e "${VERT}[OK] Plateforme démarrée${NC}"
        echo "  - Grafana  : http://localhost:3000   (identifiants dans .env)"
        echo "  - Node-RED : http://127.0.0.1:1880"
        echo "  - InfluxDB : http://127.0.0.1:8086"
        echo "  - MQTT     : localhost:1883 (authentification obligatoire)"
        ;;
    down)
        docker compose down
        ;;
    clean)
        echo -e "${ROUGE}[INFO] Suppression des conteneurs, volumes et secrets générés...${NC}"
        docker compose down -v
        rm -f mosquitto/config/passwd
        ;;
    logs)
        docker compose logs -f
        ;;
    status)
        docker compose ps
        ;;
    *)
        echo "Usage: ./start.sh {up|down|clean|logs|status}"
        exit 1
        ;;
esac
