# Projet Smart Campus — Supervision de l'éclairage extérieur intelligent (Cas B)

**Formation :** Master 2 RSA — Réseaux : cloud et Internet des objets (Université Paris Cité)  
**Cas d'usage :** Cas B — Éclairage extérieur intelligent  

---

## 1. Description du projet

Ce projet met en œuvre une plateforme cloud conteneurisée permettant de collecter, traiter, stocker et visualiser en temps réel (ou accéléré) les données de télémétrie issues d'un réseau d'éclairage extérieur simulé sur un campus universitaire.

La plateforme supervise **4 luminaires** (`lum-z1-01`, `lum-z1-02`, `lum-z2-01`, `lum-z2-02`) répartis sur **2 zones** (`Z1`, `Z2`), remontant toutes les 5 minutes leur état (`0` éteint / `1` allumé), leur puissance consommée ($W$) et la luminosité mesurée ($\text{lux}$). Elle assure également la détection automatique de quatre situations anormales et la génération d'alertes dédoublonnées.

---

## 2. Architecture de la plateforme

### Schéma d'architecture logique

```text
+-------------------+       MQTT (1883 / Auth)       +-------------------+
|  rejeu.py         | -----------------------------> |  Mosquitto        |
| (Capteurs simulés)|   campus/<zone>/eclairage/...  | (Broker MQTT)     |
+-------------------+                                +---------+---------+
                                                               |
                                                               | Subscribe (JSON)
                                                               v
+-------------------+       Requêtes Flux (HTTP)     +-------------------+
|  Grafana          | <----------------------------- |  InfluxDB 2.7     |
| (Tableaux de bord)|                                | (Base TSDB UTC)   |
+-------------------+                                +---------^---------+
                                                               |
                                                               | Écriture mesurée
                                                               | & alertes (ns)
                                                     +---------+---------+
                                                     |  Node-RED         |
                                                     | (ETL & Détection) |
                                                     +-------------------+
```

### Rôle et versions des services conteneurisés

Tous les services sont déployés sur un réseau Docker isolé (`campus-net`) avec des versions d'images strictement figées :

| Service | Image / Technologie | Version | Port exposé | Rôle |
| :--- | :--- | :--- | :--- | :--- |
| **Mosquitto** | `eclipse-mosquitto` | `2.0.20` | `1883` | Broker MQTT assurant le routage des messages IoT avec authentification obligatoire. |
| **Node-RED** | `nodered/node-red` + `node-red-contrib-influxdb` | `4.0.5` (`0.7.0`) | `127.0.0.1:1880` | Décodage JSON, validation, détection d'anomalies en temps événementiel et insertion InfluxDB. |
| **InfluxDB** | `influxdb` | `2.7.10` | `127.0.0.1:8086` | Base de données orientée séries temporelles stockant les mesures (`mesures_eclairage`) et les alertes (`alertes`). |
| **Grafana** | `grafana/grafana` | `11.3.0` | `3000` | Visualisation des indicateurs clés et du journal d'alertes via provisioning automatique. |

---

## 3. Démarrage et procédure de rejeu

### Prérequis
* Docker et Docker Compose v2 (≥ 2.20) installés — rien d'autre sur la machine pour la plateforme.
* Python 3 avec `paho-mqtt` pour le rejeu (`pip install paho-mqtt==2.1.0`).

### Étape 1 : démarrage de la plateforme (une commande)

```bash
git clone <URL_DU_DEPOT>
cd projet-smart-campus
./start.sh up
```

Au premier lancement, `start.sh` :
1. crée `.env` à partir de `.env.example` et **génère un secret aléatoire** pour chaque mot de passe et jeton vide (aucun secret n'est versionné) ;
2. calcule le hash bcrypt du mot de passe de l'éditeur Node-RED ;
3. génère le fichier de mots de passe hashés de Mosquitto (`mosquitto/config/passwd`) ;
4. construit l'image Node-RED et démarre les 4 services, en attendant qu'ils soient opérationnels (`docker compose up --wait`).

Les identifiants (Grafana, Node-RED, MQTT) sont ensuite lisibles dans `.env`.

| Service | Adresse |
| :--- | :--- |
| Grafana | http://localhost:3000 |
| Node-RED (éditeur, local uniquement) | http://127.0.0.1:1880 |
| InfluxDB (local uniquement) | http://127.0.0.1:8086 |
| Broker MQTT | `localhost:1883` (authentification obligatoire) |

### Étape 2 : génération et rejeu des données (Cas B)

Graine de l'équipe : **`<GRAINE>`** (à renseigner).

```bash
python3 scripts/generer_donnees.py --cas eclairage --graine <GRAINE> --sortie donnees.csv
set -a; source .env; set +a
python3 scripts/rejeu.py --fichier donnees.csv --hote localhost --port 1883 \
  --utilisateur "$MQTT_USER_CAPTEUR" --mot-de-passe "$MQTT_PASS_CAPTEUR" --vitesse 600
```

`--vitesse 600` rejoue 10 minutes de données par seconde (24 h en ≈ 2 min 30) ; `--vitesse 0` publie tout sans attendre.

### Étape 3 : recette automatique de la base

```bash
python3 tests/verifier_influx.py --fichier donnees.csv
```

Vérifie que toutes les mesures sont en base avec leur horodatage d'origine et que les 4 types d'alertes ont été enregistrés, une fois chacun.

### Commandes disponibles
* `./start.sh up` : initialise les secrets locaux et démarre la plateforme.
* `./start.sh down` : arrête les conteneurs en conservant les données.
* `./start.sh clean` : supprime conteneurs, volumes et fichier `passwd` (le `.env` est conservé).
* `./start.sh logs` / `./start.sh status` : journaux et état des services.

---

## 4. Détection d'anomalies et justification des seuils

### Gestion de l'horloge de référence (Event-Time)
Le script `rejeu.py` accélérant l'écoulement du temps, l'utilisation de l'horloge système de la machine hôte (`Date.now()`) fausserait la détection d'absence de données. Le moteur de traitement dans Node-RED s'appuie donc exclusivement sur le champ **`horodatage`** (UTC ISO 8601) embarqué dans chaque message JSON :
* Les mesures sont enregistrées dans InfluxDB avec leur horodatage d'origine : il est transmis au nœud InfluxDB dans le champ réservé `time` (précision `ns`). Le test `tests/verifier_influx.py` compare le premier et le dernier instant en base à ceux du fichier rejoué.
* Avant traitement, chaque message est **validé** (champs présents, `etat` ∈ {0, 1}, valeurs numériques, horodatage lisible) ; un message invalide est rejeté et signalé dans le journal Node-RED.
* La détection de silence compare l'horodatage courant $t_n$ avec le dernier horodatage reçu $t_{n-1}$ pour ce même luminaire.

### Règles et justification des seuils (Cas B)

L'observation de notre jeu de données (graine de l'équipe, 1 132 mesures sur 24 h) montre que :
* La période d'éclairage programmée s'étend de **18h00 à 06h00 UTC**.
* Un luminaire allumé (`etat == 1`) consomme environ **$55\text{ W} \pm 2\text{ W}$** ; éteint (`etat == 0`), sa consommation résiduelle est inférieure à **$1\text{ W}$**.
* La fréquence d'échantillonnage nominale est de **1 mesure toutes les 5 minutes**.

| Type d'anomalie | Règle de détection implémentée | Justification du seuil |
| :--- | :--- | :--- |
| **`LUMINAIRE_MUET`** | $\Delta t = t_n - t_{n-1} > 15\text{ min}$ | Tolère jusqu'à 2 paquets perdus consécutifs (10 min) avant de signaler une perte de connectivité avérée. |
| **`VALEUR_ABERRANTE`** | $P < 0\text{ W}$ ou $P > 500\text{ W}$ | Un luminaire extérieur nominal consomme ~55 W ; toute valeur négative ou supérieure à 500 W traduit une erreur capteur. |
| **`ALLUME_HORS_PLAGE`** | `etat == 1` et $06\text{h} \le \text{heure}_{\text{UTC}} < 18\text{h}$ | Correspond strictement à la plage diurne durant laquelle l'éclairage doit être coupé. |
| **`PANNE_PRESUMEE`** | `etat == 1` et $P < 10\text{ W}$ (hors aberration) | Le relais commande l'allumage mais l'ampoule ou le ballast ne consomme plus de courant. |

### Dédoublonnage des alertes
Pour éviter une alerte à chaque pas de 5 minutes lors d'une panne durable, Node-RED maintient une machine à états par luminaire (`flow.get("etat_<luminaire>")`). Une alerte n'est émise qu'au front montant de l'anomalie (`false -> true`) et se réarme lors du retour à la normale. L'absence de données produit une seule alerte par trou (au premier message qui suit).

Si l'horodatage d'un luminaire recule de plus d'une heure (nouveau rejeu du fichier), sa mémoire est réinitialisée : la démonstration peut être rejouée sans redémarrer Node-RED.

Les alertes sont enregistrées dans la mesure InfluxDB `alertes` (tags `type`, `luminaire`, `zone`) et affichées dans Grafana (compteur par type et journal).

---

## 5. Sécurité et gestion des secrets

* **Authentification MQTT obligatoire :** `allow_anonymous false` ; deux comptes aux mots de passe hashés (`mosquitto_passwd`).
* **Moindre privilège sur les sujets (ACL) :** `capteur` ne peut que **publier** sur `campus/+/eclairage/+`, `nodered` ne peut que **lire** ces sujets (`mosquitto/config/acl`).
* **Aucun secret dans Git :** `.env.example` ne contient que des noms de variables ; `start.sh` génère des secrets aléatoires dans `.env`, exclu par `.gitignore` avec `mosquitto/config/passwd`. Les identifiants des nœuds Node-RED (`flows_cred.json`) ne contiennent que des références `${MQTT_USER}`, `${INFLUX_TOKEN}`… résolues à partir de l'environnement du conteneur. Le pipeline CI analyse tout l'historique Git avec **gitleaks**.
* **Exposition minimale :** seuls le broker (1883, pour les capteurs) et Grafana (3000) sont exposés sur toutes les interfaces ; Node-RED et InfluxDB ne sont joignables que depuis la machine hôte (`127.0.0.1`) et entre services sur le réseau `campus-net`.
* **Interfaces protégées :** éditeur Node-RED protégé par mot de passe (`adminAuth`, hash bcrypt) ; Grafana sans accès anonyme ni inscription.

---

## 6. Approfondissement technique — Option B : intégration et déploiement continus

Pipeline GitHub Actions : `.github/workflows/ci-cd.yml`, déclenché à chaque push et pull request.

| Étape | Contenu | Ce qu'elle garantit |
| :--- | :--- | :--- |
| `qualite` | `shellcheck`, compilation des scripts Python, validité des JSON (flux, tableau de bord), contrôle « aucune image sans version », `docker compose config`, test unitaire de la détection (`tests/test_detection.js`) | Erreurs détectées avant tout déploiement |
| `secrets` | `gitleaks` sur **tout l'historique** | Aucun mot de passe, jeton ou clé dans le dépôt |
| `recette` | Sur une machine vierge (runner GitHub) : `./start.sh up`, refus de la connexion MQTT anonyme, éditeur Node-RED protégé (HTTP 401), rejeu du jeu de données, `tests/verifier_influx.py`, présence du tableau de bord Grafana, puis `./start.sh clean` | Recette de bout en bout reproductible (étape E6) |
| `publication` | Sur `main` uniquement, après une recette réussie : publication de l'image Node-RED dans `ghcr.io` (étiquettes `1.0.0` et SHA du commit) | Seule une version validée est livrée |

**Démonstration :** pousser un commit sur une branche, montrer l'exécution dans l'onglet *Actions* ; introduire volontairement une erreur (par ex. seuil de panne modifié) pour montrer le test qui échoue.

---

## 7. Tests et validation

1. **Test unitaire de la détection** : `node tests/test_detection.js donnees.csv` exécute la fonction Node-RED hors Node-RED sur le jeu de données : 4 alertes attendues (une par situation), horodatage d'origine conservé, message invalide rejeté, second rejeu correctement détecté.
2. **Démarrage à froid** : `./start.sh clean && ./start.sh up` sur une machine vierge (fait à chaque exécution du pipeline).
3. **Sécurité** : `mosquitto_pub -h localhost -t test -m hello` → `Connection Refused: not authorised` ; éditeur Node-RED → HTTP 401 sans authentification.
4. **Bout en bout** : rejeu de 24 h (≈ 1 130 mesures) puis `tests/verifier_influx.py` (mesures, horodatages, alertes) et contrôle visuel dans Grafana.

---

## 8. Choix techniques et limites

* **Tableau de bord versionné :** `grafana/dashboards/smart-campus.json` (provisionné automatiquement, non modifiable depuis l'interface) : état des luminaires, puissance par luminaire, consommation par zone, luminosité, nombre d'alertes par type, journal des alertes.
* **Choix de Node-RED pour l'alerte :** Permet d'implémenter facilement un état mémoire par capteur et une logique temporelle basée sur l'horodatage du message (Event-Time), là où les alertes natives de Grafana s'appuient sur l'horloge système.
* **Limites identifiées :**
  * Un luminaire qui devient muet **à la toute fin** du fichier CSV (sans jamais émettre de nouveau message ensuite) n'est pas détecté par une comparaison entre deux messages consécutifs ; l'ajout d'un *watchdog* basé sur l'horloge maximale globale du flux permettrait de couvrir ce cas limite.
  * Les communications MQTT et HTTP ne sont pas chiffrées (TLS relève de l'option D) ; en production, un reverse proxy HTTPS devant Grafana serait nécessaire.
  * La mémoire des luminaires (Node-RED, contexte en mémoire) est perdue au redémarrage de Node-RED.

---

## 9. Répartition du travail

Le détail est dans [`CONTRIBUTIONS.md`](CONTRIBUTIONS.md).

| Membre du binôme | Contributions principales |
| :--- | :--- |
| **Nassim Ouahrani** | *(à compléter)* |
| **Abdenour Agag** | *(à compléter)* |

---

## 10. Sources et références

* Documentation officielle Eclipse Mosquitto : [https://mosquitto.org/documentation/](https://mosquitto.org/documentation/)
* Documentation officielle Node-RED : [https://nodered.org/docs/](https://nodered.org/docs/)
* Documentation InfluxDB v2 & langage Flux : [https://docs.influxdata.com/influxdb/v2/](https://docs.influxdata.com/influxdb/v2/)
* Documentation Grafana Provisioning : [https://grafana.com/docs/grafana/latest/administration/provisioning/](https://grafana.com/docs/grafana/latest/administration/provisioning/)