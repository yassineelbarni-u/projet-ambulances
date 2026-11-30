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

## Installation locale

Pour récupérer le projet depuis GitHub et le lancer sur une machine :

```bash
git clone https://github.com/<ton-compte>/casablanca-ambulance-dispatch.git
cd casablanca-ambulance-dispatch
```

Sur la machine qui lance le projet, créer les fichiers de configuration locaux. Ils ne sont pas envoyés sur GitHub :

```bash
cp .env.example .env
cp frontend/.env.example frontend/.env
```

Dans `.env`, remplacer `REPLACE_WITH_A_LONG_RANDOM_PASSWORD` et `REPLACE_WITH_ANOTHER_LONG_RANDOM_PASSWORD` par deux mots de passe robustes différents. Ne pas partager le vrai `.env` et ne pas mettre de mot de passe dans le code ou dans une issue GitHub. Puis lancer les conteneurs :

```bash
docker compose up -d --build
```

**Prérequis de la base :** le dépôt ne contient pas encore de script d'initialisation complet qui crée toutes les tables PostGIS. `sql/affectation.sql` et `sql/donnees_reelles.sql` supposent que le schéma existe déjà. Il faut donc fournir ou ajouter un script de schéma initial avec des données de démonstration non sensibles avant de pouvoir lancer toute l'application sur une nouvelle machine. Ne pas remplacer ce script par le dump personnel `sauvegarde_avant_donnees_reelles.dump` : il est ignoré par Git et ne doit pas être publié sans vérification et assainissement.

Une fois le schéma et les données de démonstration installés, démarrer le simulateur et Spark selon leurs README, puis lancer la carte :

```bash
cd frontend
npm install
npm run dev
```

L'API est disponible sur `http://localhost:8000`, sa documentation interactive sur `http://localhost:8000/docs`, et l'interface Vite sur `http://localhost:5173`.

## Mots de passe et base de données

Le fichier `.env.example` est un modèle. Sur la machine qui lance le projet, renseigner les mots de passe dans le fichier local `.env`, qui n'est pas publié sur GitHub.

Si plusieurs personnes doivent utiliser une même base distante, ne publie jamais son mot de passe sur GitHub et n'expose pas directement PostgreSQL à Internet. Utiliser un utilisateur dédié avec des droits minimum, protéger l'accès réseau (VPN ou réseau privé) et transmettre les identifiants par un gestionnaire de mots de passe ou un canal privé sécurisé.

Les procédures détaillées et les choix techniques sont dans [api/README.md](api/README.md), [spark/README.md](spark/README.md), [simulateur/README.md](simulateur/README.md) et [frontend/README.md](frontend/README.md).

## Données cartographiques

Les arrondissements et hôpitaux sont issus d'OpenStreetMap. Attribution : © les contributeurs OpenStreetMap, données sous licence [ODbL](https://www.openstreetmap.org/copyright). Les étapes de collecte et de génération sont documentées dans [donnees/README.md](donnees/README.md).

## Publication

Ne jamais publier de fichier `.env`, de mot de passe réel, de sauvegarde de base ou de données personnelles. Le `.gitignore` à la racine exclut les configurations locales, dépendances, builds et sauvegardes `.dump`. Les fichiers `.env.example` ne contiennent que des valeurs à remplacer ou une configuration locale non secrète.