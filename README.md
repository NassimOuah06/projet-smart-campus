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
| **Node-RED** | `nodered/node-red` + `node-red-contrib-influxdb` | `4.0.5` (`0.7.0`) | `1880` | Décodage JSON, validation, détection d'anomalies en temps événementiel et insertion InfluxDB. |
| **InfluxDB** | `influxdb` | `2.7.10` | `8086` | Base de données orientée séries temporelles stockant les mesures (`mesures_eclairage`) et les alertes (`alertes`). |
| **Grafana** | `grafana/grafana` | `11.3.0` | `3000` | Visualisation des indicateurs clés et du journal d'alertes via provisioning automatique. |

---

## 3. Démarrage et procédure de rejeu

### Prérequis
* Docker et Docker Compose v2 installés.
* Python 3 avec la bibliothèque `paho-mqtt` (`pip install paho-mqtt`).

### Étape 1 : Configuration et lancement de la plateforme

1. Cloner le dépôt et se placer à la racine du projet :
   ```bash
   git clone <URL_DU_DEPOT>
   cd projet-smart-campus
   ```
2. Créer le fichier `.env` à partir du modèle (sans jamais le versionner dans Git) :
   ```bash
   cp .env.example .env
   ```
3. Démarrer l'ensemble des services en une commande :
   ```bash
   chmod +x start.sh
   ./start.sh up
   ```
   *(Le script génère automatiquement le fichier de mots de passe hashés `mosquitto/config/passwd` et démarre les 4 conteneurs.)*

### Étape 2 : Génération et rejeu des données (Cas B)

1. Générer le fichier de mesures couvrant les dernières 24 heures (remplacer `<GRAINE>` par la graine attribuée à l'équipe) :
   ```bash
   python3 scripts/generer_donnees.py --cas eclairage --graine <GRAINE> --sortie donnees.csv
   ```
2. Lancer le rejeu vers le broker MQTT authentifié (`--vitesse 600` rejoue 10 minutes de données par seconde ; `--vitesse 0` publie immédiatement) :
   ```bash
   python3 scripts/rejeu.py --fichier donnees.csv --hote localhost --port 1883 \
     --utilisateur capteur --mot-de-passe <MQTT_PASS_CAPTEUR> --vitesse 600
   ```

### Commandes d'administration disponibles
* `./start.sh up` : initialise les secrets locaux et démarre la stack.
* `./start.sh down` : arrête les conteneurs en conservant les volumes.
* `./start.sh clean` : supprime les conteneurs, les volumes persistants et le fichier `passwd` généré.
* `./start.sh logs` : affiche les journaux temps réel des conteneurs.

---

## 4. Détection d'anomalies et justification des seuils

### Gestion de l'horloge de référence (Event-Time)
Le script `rejeu.py` accélérant l'écoulement du temps, l'utilisation de l'horloge système de la machine hôte (`Date.now()`) fausserait la détection d'absence de données. Le moteur de traitement dans Node-RED s'appuie donc exclusivement sur le champ **`horodatage`** (UTC ISO 8601) embarqué dans chaque message JSON :
* Les mesures sont enregistrées dans InfluxDB avec leur horodatage d'origine (précision nanoseconde `ns`).
* La détection de silence compare l'horodatage courant $t_n$ avec le dernier horodatage reçu $t_{n-1}$ pour ce même luminaire.

### Règles et justification des seuils (Cas B)

L'observation des données nominales montre que :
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
Pour éviter le spam d'alertes à chaque pas de 5 minutes lors d'une panne durable, Node-RED maintient une machine à états par luminaire (`flow.get("etat_<luminaire>")`). Une alerte n'est émise qu'au front montant de l'anomalie (`false -> true`) et se réarme automatiquement lors du retour à la normale.

---

## 5. Sécurité et gestion des secrets

* **Authentification MQTT obligatoire :** L'accès anonyme est désactivé dans `mosquitto.conf` (`allow_anonymous false`). Deux comptes distincts avec mots de passe hashés (`mosquitto_passwd`) sont utilisés : `capteur` pour la publication et `nodered` pour la souscription.
* **Protection des secrets dans Git :** Le fichier `.gitignore` exclut explicitement `.env`, `mosquitto/config/passwd` et les fichiers de données `.csv`. Seul le modèle `.env.example` (contenant des valeurs fictives) est versionné.
* **Provisioning sécurisé :** Les jetons InfluxDB et mots de passe Grafana sont injectés via variables d'environnement au démarrage sans être codés en dur dans les fichiers YAML de provisioning.

---

## 6. Approfondissement technique

*(Section à adapter selon l'option retenue pour l'étape E6 — exemple rédigé pour l'Option D : Sécurité réseau & TLS)*

* **Option choisie :** **D — Sécurité réseau** (Chiffrement TLS des communications MQTT et contrôle d'accès par ACL).
* **Mise en œuvre :**
  * Déploiement d'une autorité de certification locale (CA) et signature d'un certificat serveur pour Mosquitto.
  * Activation de l'écoute chiffrée sur le port `8883` (`cafile`, `certfile`, `keyfile`) et utilisation de l'option `--cafile certs/ca.crt` lors du rejeu.
  * Mise en place d'un fichier d'ACL Mosquitto (`acl.conf`) restreignant l'utilisateur `capteur` au droit `write` sur `campus/+/eclairage/+` et l'utilisateur `nodered` au droit `read` sur ce même motif de sujets.

---

## 7. Tests et validation

1. **Test de démarrage à froid :** Exécution de `./start.sh clean && ./start.sh up` sur une instance vierge ; vérification du démarrage des 4 conteneurs (`docker ps`) et du provisioning automatique de la source InfluxDB et du tableau de bord Grafana.
2. **Test de sécurité :** Tentative de connexion anonyme via `mosquitto_pub -h localhost -t test -m "hello"` $\rightarrow$ rejetée avec l'erreur `Connection Refused: not authorised`.
3. **Validation fonctionnelle de bout en bout :** Rejeu d'un jeu de données de 24 h (1152 mesures) et vérification dans InfluxDB et Grafana de la présence des courbes de puissance, d'état, de luminosité ainsi que du déclenchement unique des 4 types d'alertes attendues.

---

## 8. Choix techniques et limites

* **Choix de Node-RED pour l'alerte :** Permet d'implémenter facilement un état mémoire par capteur et une logique temporelle basée sur l'horodatage du message (Event-Time), là où les alertes natives de Grafana s'appuient sur l'horloge système.
* **Limites identifiées :**
  * Un luminaire qui devient muet **à la toute fin** du fichier CSV (sans jamais émettre de nouveau message ensuite) n'est pas détecté par une comparaison entre deux messages consécutifs ; l'ajout d'un *watchdog* basé sur l'horloge maximale globale du flux permettrait de couvrir ce cas limite.
  * En environnement de production réel, l'exposition des ports `1880` (Node-RED) et `8086` (InfluxDB) sur l'hôte devrait être supprimée au profit d'un accès uniquement interne sur `campus-net` et d'un reverse proxy HTTPS devant Grafana.

---

## 9. Répartition du travail

| Membre du binôme | Contributions principales |
| :--- | :--- |
| **Membre 1** | Architecture Docker Compose, script d'automatisation `start.sh`, configuration sécurisée de Mosquitto et approfondissement technique. |
| **Membre 2** | Développement du flux Node-RED (décodage, détection d'anomalies Event-Time, anti-rebond), configuration InfluxDB v2 et création/export du tableau de bord Grafana. |

---

## 10. Sources et références

* Documentation officielle Eclipse Mosquitto : [https://mosquitto.org/documentation/](https://mosquitto.org/documentation/)
* Documentation officielle Node-RED : [https://nodered.org/docs/](https://nodered.org/docs/)
* Documentation InfluxDB v2 & langage Flux : [https://docs.influxdata.com/influxdb/v2/](https://docs.influxdata.com/influxdb/v2/)
* Documentation Grafana Provisioning : [https://grafana.com/docs/grafana/latest/administration/provisioning/](https://grafana.com/docs/grafana/latest/administration/provisioning/)