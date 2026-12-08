#!/usr/bin/env bash
set -euo pipefail

# Couleurs pour l'affichage
VERT='\033[0;32m'
JAUNE='\033[1;33m'
ROUGE='\033[0;31m'
NC='\033[0m'

ACTION="${1:-up}"

init_env() {
    if [ ! -f .env ]; then
        echo -e "${JAUNE}[INFO] Fichier .env absent, copie depuis .env.example...${NC}"
        cp .env.example .env
    fi

    # Chargement des variables d'environnement
    set -a
    source .env
    set +a

    mkdir -p nodered/data mosquitto/config

    echo -e "${VERT}[INFO] Génération du fichier de mots de passe Mosquitto...${NC}"
    # Détection du chemin hôte compatible Windows (Git Bash/MSYS2) et Linux/macOS
    if command -v cygpath >/dev/null 2>&1; then
        HOST_PWD="$(cygpath -w "$(pwd)")"
    else
        HOST_PWD="$(pwd)"
    fi

    echo -e "${VERT}[INFO] Génération du fichier de mots de passe Mosquitto...${NC}"
    MSYS_NO_PATHCONV=1 docker run --rm -v "${HOST_PWD}/mosquitto/config:/mosquitto/config" eclipse-mosquitto:2.0.20 \
        sh -c "mosquitto_passwd -b -c /mosquitto/config/passwd '${MQTT_USER_CAPTEUR}' '${MQTT_PASS_CAPTEUR}' && \
               mosquitto_passwd -b /mosquitto/config/passwd '${MQTT_USER_NODERED}' '${MQTT_PASS_NODERED}'"    
}

case "$ACTION" in
    up)
        init_env
        echo -e "${VERT}[INFO] Construction et démarrage des services Smart Campus...${NC}"
        docker compose up -d --build
        echo -e "${VERT}[OK] Plateforme démarrée !${NC}"
        echo "  - Node-RED : http://localhost:1880"
        echo "  - InfluxDB : http://localhost:8086"
        echo "  - Grafana  : http://localhost:3000"
        ;;
    down)
        echo -e "${JAUNE}[INFO] Arrêt des conteneurs...${NC}"
        docker compose down
        ;;
    clean)
        echo -e "${ROUGE}[INFO] Suppression complète (conteneurs, volumes et mots de passe)...${NC}"
        docker compose down -v
        rm -f mosquitto/config/passwd
        ;;
    logs)
        docker compose logs -f
        ;;
    *)
        echo "Usage: ./start.sh {up|down|clean|logs}"
        exit 1
        ;;
esac