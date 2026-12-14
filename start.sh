#!/usr/bin/env bash
# Démarrage de la plateforme Smart Campus en une commande.
# Usage : ./start.sh {up|down|clean|logs|status}
set -euo pipefail
cd "$(dirname "$0")"

VERT='\033[0;32m'
JAUNE='\033[1;33m'
ROUGE='\033[0;31m'
NC='\033[0m'

MOSQUITTO_IMAGE="eclipse-mosquitto:2.0.20"
NODERED_IMAGE="nodered/node-red:4.0.5"
ACTION="${1:-up}"

secret() {
    # 32 caractères alphanumériques aléatoires (Linux, macOS, Git Bash)
    LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32 || true
}

chemin_hote() {
    # Chemin compatible Docker sous Windows (Git Bash/MSYS2) et Linux/macOS
    if command -v cygpath >/dev/null 2>&1; then cygpath -w "$(pwd)"; else pwd; fi
}

init_env() {
    if [ ! -f .env ]; then
        echo -e "${JAUNE}[INFO] .env absent : création avec des secrets aléatoires...${NC}"
        while IFS= read -r ligne || [ -n "$ligne" ]; do
            # Une variable sans valeur reçoit un secret aléatoire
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

    # Hash bcrypt du mot de passe de l'éditeur Node-RED (calculé une seule fois)
    if [ -z "${NODERED_ADMIN_HASH:-}" ]; then
        echo -e "${VERT}[INFO] Calcul du hash du mot de passe Node-RED...${NC}"
        NODERED_ADMIN_HASH="$(docker run --rm --entrypoint node -w /usr/src/node-red "$NODERED_IMAGE" \
            -e "process.stdout.write(require('bcryptjs').hashSync(process.argv[1], 10))" "$NODERED_ADMIN_PASSWORD")"
        echo "NODERED_ADMIN_HASH='${NODERED_ADMIN_HASH}'" >> .env
        export NODERED_ADMIN_HASH
    fi

    mkdir -p nodered/data mosquitto/config
    # Node-RED tourne avec l'UID 1000 dans son conteneur : il doit pouvoir écrire
    # ses fichiers internes dans le dossier monté (sinon échec sous Linux si l'UID diffère)
    chmod a+rwX nodered/data 2>/dev/null || true

    # --entrypoint sh : on court-circuite le script d'entrée de l'image, qui ferait
    # un chown récursif du dossier monté (il n'appartiendrait plus à l'utilisateur).
    # Seul passwd est attribué à l'utilisateur mosquitto, qui doit pouvoir le lire.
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
        echo "  - Node-RED : http://127.0.0.1:1880   (identifiants dans .env)"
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
