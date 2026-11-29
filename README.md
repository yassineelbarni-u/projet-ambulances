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

## Configuration locale

1. Copier `.env.example` vers `.env` à la racine et remplacer les deux valeurs `REPLACE_WITH_...` par des mots de passe aléatoires robustes.
2. Copier `frontend/.env.example` vers `frontend/.env`.
3. Démarrer les services Docker avec `docker compose up -d --build`.
4. Préparer le schéma PostGIS à l'aide des scripts SQL du dossier `sql/`, puis démarrer le simulateur et le job Spark selon leurs README respectifs.
5. Démarrer la carte avec `cd frontend && npm install && npm run dev`.

L'API est disponible sur `http://localhost:8000`, sa documentation interactive sur `http://localhost:8000/docs`, et l'interface Vite sur `http://localhost:5173`.

Les procédures détaillées et les choix techniques sont dans [api/README.md](api/README.md), [spark/README.md](spark/README.md), [simulateur/README.md](simulateur/README.md) et [frontend/README.md](frontend/README.md).

## Données cartographiques

Les arrondissements et hôpitaux sont issus d'OpenStreetMap. Attribution : © les contributeurs OpenStreetMap, données sous licence [ODbL](https://www.openstreetmap.org/copyright). Les étapes de collecte et de génération sont documentées dans [donnees/README.md](donnees/README.md).

## Publication

Ne jamais publier de fichier `.env`, de mot de passe réel, de sauvegarde de base ou de données personnelles. Le `.gitignore` à la racine exclut les configurations locales, dépendances, builds et sauvegardes `.dump`. Les fichiers `.env.example` ne contiennent que des valeurs à remplacer ou une configuration locale non secrète.