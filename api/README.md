# API FastAPI — Brief 3

## Lancement

Le port **8000** a été vérifié libre avant l’ajout du service. Les services
existants (postgis, pgadmin, kafka, spark) n’ont **pas été modifiés** : une
seule entrée `api` a été ajoutée à `docker-compose.yml`, sans `depends_on`
(pour ne pas réveiller/recréer les conteneurs déjà lancés avec `docker run`).

```bash
cd ~/projet-ambulances
docker compose up -d --build api
docker logs -f api-ambulances
```

- Image : `python:3.12-slim`, image projet `ambulances-api:1.0`.
- Conteneur : `api-ambulances`, réseau `projet-ambulances_default`.
- Connexion : `postgis-ambulances:5432`, base `ambulances_casablanca`.
- Documentation interactive : http://localhost:8000/docs
- Schéma OpenAPI : http://localhost:8000/openapi.json

Versions figées dans `requirements.txt` : FastAPI 0.165.0, uvicorn 0.55.0,
psycopg 3.3.9 + psycopg-pool 3.3.3, pydantic 2.14.4, et leurs dépendances
directes (starlette 1.10.0, h11 0.16.0, anyio 4.16.0, etc.).

## Choix techniques

- **psycopg 3 avec pool** (`min_size=1`, `max_size=8`). Attention :
  `row_factory=dict_row` se passe via `kwargs={...}` dans `psycopg_pool` 3.3,
  pas en argument direct du constructeur (bug rencontré au premier lancement,
  corrigé).
- **Toutes les requêtes SQL sont paramétrées** (`%s`) : aucune concaténation.
  Les entrées sont en plus validées par Pydantic (`lon`, `lat`, `gravite`).
- Les géométries sont renvoyées en **GeoJSON / EPSG:4326** via
  `ST_Transform(geom, 4326)` et `ST_AsGeoJSON`, directement exploitables par
  Leaflet.
- Les communes sont allégées avec `ST_Simplify(geom, 100)` (100 mètres en UTM)
  avant reprojection.
- CORS limité à `http://localhost:5173` et `http://127.0.0.1:5173`.

## Note de conception (à raconter à l’oral)

`POST /incidents` **écrit directement dans PostGIS** dans une transaction :
insertion du point 4326→32629, calcul de `id_commune` par `ST_Contains`, puis
appel de `affecter_incident()`. La réponse est synchrone, ce qui est ce qu’attend
la carte (clic → affectation immédiate affichée).

Les incidents du **simulateur** passent par **Kafka → Spark → PostGIS**. Les
deux voies appellent la **même fonction SQL** `affecter_incident()` : une seule
logique KNN (GiST `<->`), aucune duplication de règles métier.

## Endpoints

| Méthode | Route | Rôle |
|---|---|---|
| GET | `/health` | État API + base |
| GET | `/ambulances` | 50 positions actuelles, GeoJSON |
| GET | `/hopitaux` | 50 hôpitaux OSM, GeoJSON |
| GET | `/communes` | 16 arrondissements simplifiés, GeoJSON |
| GET | `/incidents?limit=20` | Derniers incidents avec commune, GeoJSON |
| GET | `/incidents/{id}/affectation` | 3 ambulances, hôpital, distances, coordonnées et lignes (via `v_affectations_geo`) |
| POST | `/incidents` | Création + affectation immédiate |
| GET | `/stats` | Compteurs libres/occupées, incidents, affectations, positions |

Un point dans l’emprise mais **hors de tout arrondissement** est accepté :
`id_commune = NULL`, `hors_commune = true` et un message explicite dans la
réponse. Si aucune ambulance n’est libre, `affecter_incident()` renvoie 0,
la liste `ambulances` est vide et un message clair est renvoyé (pas de 500).

Voir `exemples_curl.sh` pour tous les appels.

## Validation effectuée

| Contrôle | Résultat |
|---|---|
| `/docs` | HTTP 200 (Swagger UI), 7 chemins / 8 opérations dans OpenAPI |
| `/health` | HTTP 200, `PostgreSQL 17.0`, base `ambulances_casablanca` |
| `/ambulances` | 50 features, `Point`, ex. `[-7.663341, 33.534157]` |
| `/hopitaux` / `/communes` | 50 / 16 features |
| `/incidents` | 20 derniers incidents, coordonnées lon/lat |
| `/stats` | 27 libres, 23 occupées, 900 incidents, 2 700 affectations, 224 738 positions (au moment du test) |
| POST valide (id 902) | 201, commune *Ben M'Sick*, 3 ambulances triées, hôpital à 466,88 m |
| Vérification KNN à la main | Requête `ORDER BY geom <-> point` sur le snapshot renvoyé : 695,81 / 2 547,36 / 2 596,90 m → **ordre identique** à la réponse API ; lignes en base identiques |
| POST hors commune (id 904) | 201, `id_commune = NULL`, `hors_commune = true`, message explicite, 3 ambulances |
| Temps de `POST /incidents` | **8,58 / 5,48 / 4,33 / 3,71 / 3,70 ms** (5 appels) |
| Point invalide (`lon=-7.9`, `gravite=9`) | **422** |
| Injection dans `lon` (chaîne SQL) | **422** (`float_parsing`) |
| Injection dans `?limit=` | **422** (`int_parsing`) ; tables intactes |
| CORS | header présent pour `localhost:5173` et `127.0.0.1:5173`, absent pour une origine inconnue |
| Aucune ambulance libre | Testé côté SQL dans une transaction **annulée** : 0 affectation, 0 ligne ; aucun impact sur les données live |
| Pipeline | Simulateur PID 382375 et job Spark PID 91442/91448/91501 inchangés, 0 erreur dans les logs |

Les ambulances se déplaçant toutes les 2 secondes, un KNN rejoué plusieurs
secondes après le POST donne naturellement d’autres distances : la comparaison
doit être faite sur le snapshot de coordonnées renvoyé par l’API (c’est ce qui a
été fait ci-dessus).
