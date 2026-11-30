# Casablanca Ambulance Dispatch

Projet de simulation et de suivi géospatial d'une flotte d'ambulances à Casablanca. Il combine un flux temps réel de positions et d'incidents, une affectation spatiale des ambulances disponibles et une carte web de supervision.

## Fonctionnalités

- Simulation de 50 ambulances et génération d'incidents dans les arrondissements de Casablanca.
- Transport des événements par Apache Kafka et traitement en continu avec Apache Spark et Apache Sedona.
- Stockage des données et calculs géospatiaux dans PostgreSQL/PostGIS.
- Affectation des trois ambulances libres les plus proches d'un incident et recherche de l'hôpital le plus proche.
- API FastAPI avec données GeoJSON et création d'incident depuis la carte.
- Interface React/Leaflet avec positions, incidents, hôpitaux et détails des affectations.

Les distances d'affectation sont calculées à vol d'oiseau, et non selon un itinéraire routier.

## Architecture

```text
Simulateur Python -> Kafka -> Spark + Sedona -> PostgreSQL/PostGIS
                                                ^              ^
                                                |              |
                                          API FastAPI <-> React + Leaflet
```

Les incidents créés depuis l'interface passent directement par l'API pour afficher leur affectation immédiatement. Le simulateur envoie ses événements via Kafka et Spark. Les deux chemins réutilisent la logique SQL d'affectation.

## Technologies

Python, FastAPI, Apache Kafka, Apache Spark, Apache Sedona, PostgreSQL/PostGIS, React, Vite et Leaflet. L'environnement des services est décrit dans `docker-compose.yml`.

## Démarrage rapide (machine déjà configurée)

Prérequis : Docker démarré, fichier `.env` renseigné, environnement virtuel du simulateur et `node_modules` du frontend déjà installés (voir la section « Machine neuve » plus bas si ce n'est pas le cas).

```bash
cd ~/projet-ambulances

bash start.sh      # démarre PostGIS, Kafka, pgAdmin, API, Spark, simulateur et frontend
bash status.sh     # affiche l'état et deux mesures des compteurs espacées de 4 s
bash stop.sh       # arrête tout, sans supprimer les volumes ni les données
```

| Service | Adresse |
|---|---|
| Carte React | http://localhost:5173 |
| API FastAPI | http://localhost:8000 |
| Documentation interactive | http://localhost:8000/docs |
| pgAdmin | http://localhost:5051 |
| PostgreSQL/PostGIS | `localhost:5434` |
| Kafka (depuis l'hôte) | `localhost:9094` |

`start.sh` est idempotent : le relancer ne crée pas de second simulateur, de second Vite ni de second job Spark. Les sorties sont dans `logs/simulateur.log` et `logs/frontend.log`. `stop.sh` utilise uniquement `docker stop` et ne supprime aucun conteneur, volume ni donnée.

## Machine neuve : installation détaillée

Prérequis à installer une fois : Git, Docker avec le plugin Compose (`docker compose version`), Python 3 avec `venv`, Node.js et npm, `curl` et `lsof`. Les scripts sont écrits pour Bash.

### 1. Récupérer le projet et créer les fichiers de configuration

```bash
git clone https://github.com/<ton-compte>/casablanca-ambulance-dispatch.git
cd casablanca-ambulance-dispatch

cp .env.example .env
cp frontend/.env.example frontend/.env
```

Dans `.env`, remplacer `REPLACE_WITH_A_LONG_RANDOM_PASSWORD` et `REPLACE_WITH_ANOTHER_LONG_RANDOM_PASSWORD` par deux mots de passe robustes différents. Ne jamais publier le vrai `.env`.

### 2. Démarrer PostgreSQL/PostGIS, Kafka et pgAdmin

Sur une machine neuve, les conteneurs n'existent pas encore : `docker compose` les crée. Démarrer **service par service** :

```bash
docker compose up -d postgis
docker compose up -d kafka
docker compose up -d pgadmin
```

> Sur la machine de développement actuelle, `postgis-ambulances` et `pgadmin-ambulances` ont été créés avec `docker run` (hors Compose). `start.sh` les démarre donc avec `docker start`. Ne pas lancer `docker compose up -d` sans nom de service sur cette machine : Compose tenterait de recréer des conteneurs portant déjà ces noms. La migration vers Compose est possible mais n'a pas été appliquée.

### 3. Créer le schéma et charger les données

PostGIS doit déjà être installé dans la base (l'image `postgis/postgis` le fait à la création). Appliquer ensuite le schéma versionné :

```bash
docker exec -i postgis-ambulances psql -U postgres -d ambulances_casablanca < sql/schema.sql
docker exec -i postgis-ambulances psql -U postgres -d ambulances_casablanca < sql/donnees_reelles.sql
```

`sql/schema.sql` a été généré depuis la base réelle avec `pg_dump --schema-only --no-owner --schema=public`. Il contient les tables, séquences, index GiST, contraintes (dont `UNIQUE (id_incident, rang)`), la fonction `affecter_incident()` et la vue `v_affectations_geo`. Il ne contient aucune donnée.

`sql/affectation.sql` devient redondant pour une installation neuve : la fonction, la vue et la contrainte sont désormais dans `schema.sql`. Le fichier est conservé pour référence et reste relançable sur une base existante.

Pour vérifier le schéma sans toucher à `ambulances_casablanca`, utiliser une base temporaire :

```bash
docker exec postgis-ambulances psql -U postgres -d postgres -c "CREATE DATABASE test_schema;"
docker exec postgis-ambulances psql -U postgres -d test_schema -c "CREATE EXTENSION postgis;"
docker exec -i postgis-ambulances psql -U postgres -d test_schema < sql/schema.sql
docker exec postgis-ambulances psql -U postgres -d postgres -c "DROP DATABASE test_schema;"
```

### 4. Installer le simulateur et le frontend

```bash
cd simulateur
python3 -m venv venv
venv/bin/pip install -r requirements.txt
cd ../frontend
npm install
```

### 5. Démarrer l'application

```bash
cd ..
bash start.sh
```

`start.sh` vérifie Docker, attend PostGIS et Kafka, crée les topics manquants, démarre l'API et le conteneur Spark, lance le job Spark, le simulateur et le frontend. Il vérifie le schéma avant de démarrer et affiche un message explicite si `sql/schema.sql` n'a pas été appliqué.

L'API est disponible sur `http://localhost:8000`, sa documentation interactive sur `http://localhost:8000/docs`, et l'interface Vite sur `http://localhost:5173`.

## Mots de passe et base de données

Le fichier `.env.example` est un modèle. Sur la machine qui lance le projet, renseigner les mots de passe dans le fichier local `.env`, qui n'est pas publié sur GitHub.

Si plusieurs personnes doivent utiliser une même base distante, ne publie jamais son mot de passe sur GitHub et n'expose pas directement PostgreSQL à Internet. Utiliser un utilisateur dédié avec des droits minimum, protéger l'accès réseau (VPN ou réseau privé) et transmettre les identifiants par un gestionnaire de mots de passe ou un canal privé sécurisé.

Les procédures détaillées et les choix techniques sont dans [api/README.md](api/README.md), [spark/README.md](spark/README.md), [simulateur/README.md](simulateur/README.md) et [frontend/README.md](frontend/README.md).

## Données cartographiques

Les arrondissements et hôpitaux sont issus d'OpenStreetMap. Attribution : © les contributeurs OpenStreetMap, données sous licence [ODbL](https://www.openstreetmap.org/copyright). Les étapes de collecte et de génération sont documentées dans [donnees/README.md](donnees/README.md).

## Publication

Ne jamais publier de fichier `.env`, de mot de passe réel, de sauvegarde de base ou de données personnelles. Le `.gitignore` à la racine exclut les configurations locales (`.env`), les dépendances (`node_modules/`, `venv/`), les builds (`dist/`), les journaux et PID (`logs/`, `*.log`, `*.pid`), les checkpoints Spark et les sauvegardes `.dump`. Les fichiers `.env.example` ne contiennent que des valeurs à remplacer ou une configuration locale non secrète.