# Smart Campus — Éclairage extérieur intelligent

M2 RSA — Réseaux : cloud et Internet des objets, Université Paris Cité
**Groupe G3** · Graine `6054` · Cas d'usage **B** (éclairage extérieur) · Approfondissement **B** (CI/CD)

---

## 1. Description

Plateforme conteneurisée qui reçoit les mesures de 4 luminaires simulés (2 zones), les valide, les enregistre et les affiche dans un tableau de bord, avec des alertes en cas de fonctionnement anormal.

Chaque luminaire envoie toutes les 5 minutes son état (0/1), sa puissance (W) et la luminosité (lux).

---

## 2. Architecture

```text
rejeu.py ──MQTT──> Mosquitto ──MQTT──> Node-RED ──HTTP──> InfluxDB <──HTTP── Grafana
(capteurs)         (broker)           (traitement,        (base)            (tableau de bord,
                                       alertes)                              alertes)
```

| Service | Image | Port publié | Rôle |
| :--- | :--- | :--- | :--- |
| Mosquitto | `eclipse-mosquitto:2.0.20` | `1883` | Broker MQTT, authentification obligatoire |
| Node-RED | `nodered/node-red:4.0.5` | `127.0.0.1:1880` | Décodage, validation, détection, écriture en base |
| InfluxDB | `influxdb:2.7.10` | `127.0.0.1:8086` | Stockage des mesures et des alertes |
| Grafana | `grafana/grafana:11.3.0` | `3000` | Tableau de bord |

**Plan des réseaux.** Un réseau Docker unique, `campus-net`. Les services se joignent par leur nom.

| Flux | Port | Réseau |
| :--- | :--- | :--- |
| `rejeu.py` → `mosquitto` | MQTT 1883 | publié sur l'hôte |
| `nodered` → `mosquitto` | MQTT 1883 | interne |
| `nodered` → `influxdb` | HTTP 8086 | interne |
| `grafana` → `influxdb` | HTTP 8086 | interne |
| navigateur → `grafana` | HTTP 3000 | publié sur l'hôte |
| navigateur → `nodered`, `influxdb` | 1880, 8086 | `127.0.0.1` uniquement |

---

## 3. Démarrage

**Prérequis :** Docker avec Docker Compose v2 ; Python 3 et `pip install paho-mqtt==2.1.0` pour le rejeu.

```bash
git clone https://github.com/NassimOuah06/projet-smart-campus.git
cd projet-smart-campus
./start.sh up
```

`start.sh` crée `.env` avec des mots de passe aléatoires, génère les mots de passe hashés de Mosquitto, puis démarre les 4 services. Les identifiants sont dans `.env`.

**Jeu de données et rejeu :**

```bash
python3 scripts/generer_donnees.py --cas eclairage --graine 6054 --sortie donnees.csv
set -a; source .env; set +a
python3 scripts/rejeu.py --fichier donnees.csv --hote localhost --port 1883 \
  --utilisateur "$MQTT_USER_CAPTEUR" --mot-de-passe "$MQTT_PASS_CAPTEUR" --vitesse 600
```

Grafana : http://localhost:3000 — dossier *Smart Campus*.

Autres commandes : `./start.sh down` (arrêt), `./start.sh clean` (tout supprimer), `./start.sh logs`, `./start.sh status`.

---

## 4. Détection d'anomalies

**Horloge de référence.** Le rejeu accélère le temps : l'horloge de la machine n'est donc pas fiable. Toute la détection utilise l'**horodatage de la mesure**, qui est aussi l'instant enregistré dans InfluxDB.

**Seuils, déduits de nos données** (graine 6054, 1 134 mesures) : un luminaire allumé consomme en moyenne 55,0 W (écart-type 2,1 W, de 49,5 à 60,9 W) ; éteint, au plus 0,9 W.

| Alerte | Règle | Justification |
| :--- | :--- | :--- |
| `LUMINAIRE_MUET` | plus de 15 min entre deux mesures | 3 mesures manquées sur un pas de 5 min |
| `VALEUR_ABERRANTE` | puissance < 0 W ou > 500 W | environ 8 fois le maximum observé |
| `ALLUME_HORS_PLAGE` | allumé entre 6 h et 18 h UTC | plage prévue : 18 h – 6 h |
| `PANNE_PRESUMEE` | allumé et puissance < 10 W | entre éteint (≤ 0,9 W) et allumé (≥ 49,5 W) |

**Une alerte par situation.** Node-RED garde un état par luminaire et n'émet l'alerte qu'au début de l'anomalie ; elle se réarme au retour à la normale.

Les messages incomplets ou mal formés sont rejetés. Les alertes sont enregistrées dans la mesure `alertes` d'InfluxDB et affichées dans Grafana.

---

## 5. Sécurité

- **Broker :** accès anonyme refusé (`allow_anonymous false`), deux comptes (`capteur`, `nodered`) aux mots de passe hashés.
- **Secrets :** aucun dans Git. `.env` et `passwd` sont générés localement et ignorés par `.gitignore`. `flows_cred.json` ne contient que des références `${VARIABLE}`.
- **Exposition minimale :** seuls MQTT (1883) et Grafana (3000) sont publiés ; Node-RED et InfluxDB n'écoutent que sur `127.0.0.1`.

---

## 6. Approfondissement — CI/CD (option B)

Pipeline GitHub Actions (`.github/workflows/ci-cd.yml`), lancé à chaque push :

| Job | Rôle |
| :--- | :--- |
| `qualite` | Analyse des scripts, JSON valides, versions d'images figées, test de la détection |
| `secrets` | Recherche de secrets dans tout l'historique Git (gitleaks) |
| `recette` | Sur une machine vierge : démarrage, refus de l'accès anonyme, rejeu, vérification de la base et du tableau de bord |
| `publication` | Sur `main` uniquement : publication de l'image Node-RED validée sur ghcr.io |

---

## 7. Tests

| Test | Commande | Résultat attendu |
| :--- | :--- | :--- |
| Détection | `node tests/test_detection.js donnees.csv` | 4 alertes, une par situation |
| Base de données | `python3 tests/verifier_influx.py --fichier donnees.csv` | `RECETTE OK` |
| Accès anonyme | `mosquitto_pub -h localhost -t test -m x` | `not authorised` |
| Services démarrés | `./start.sh status` | 4 services *running* |
| Node-RED → Mosquitto | `docker compose logs nodered \| grep -i "connected to broker"` | une ligne de connexion |
| Node-RED → InfluxDB | `docker exec sc-nodered curl -s http://influxdb:8086/health` | `"status":"pass"` |
| Grafana → InfluxDB | `docker exec sc-grafana wget -qO- http://influxdb:8086/health` | `"status":"pass"` |

---

## 8. Choix et limites

**Choix**
- **Docker Compose :** toute la plateforme dans un fichier versionné, démarrage identique partout.
- **Mosquitto :** broker MQTT léger et standard.
- **Node-RED :** permet de garder un état par luminaire et de raisonner sur l'horodatage des mesures.
- **InfluxDB :** base de séries temporelles qui accepte l'horodatage d'origine.
- **Grafana :** tableau de bord et source de données entièrement provisionnés par fichiers.

**Limites**
- L'alerte « luminaire muet » est émise quand le luminaire réémet, pas au début du silence. Un luminaire qui ne réémet jamais ne serait pas signalé.
- Pas de chiffrement TLS (hors périmètre de l'option B).
- L'état des alertes est perdu si Node-RED redémarre.

---

## 9. Répartition du travail

Détail dans [`CONTRIBUTIONS.md`](CONTRIBUTIONS.md).

| Membre | Contributions principales |
| :---            | :---             |
| Abdenour Agag   | *(à compléter)*  |
| Amir Doudou     | *(à compléter)*  |
| Nassim Ouahrani | *(à compléter)*  |


---

## 10. Sources

- Mosquitto : https://mosquitto.org/documentation/
- Node-RED : https://nodered.org/docs/
- InfluxDB 2 : https://docs.influxdata.com/influxdb/v2/
- Grafana (provisioning) : https://grafana.com/docs/grafana/latest/administration/provisioning/
- GitHub Actions : https://docs.github.com/actions
