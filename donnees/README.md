# Vraies données de Casablanca (communes et hôpitaux)

## Source et licence

- **Données : © contributeurs OpenStreetMap — licence ODbL** (https://www.openstreetmap.org/copyright).
- **Arrondissements** : API **Nominatim** (`lookup?osm_ids=...&format=jsonv2&polygon_geojson=1`),
  géométries GeoJSON des 16 relations `admin_level=10`.
- **Hôpitaux** : API **Overpass** (`nwr["amenity"="hospital"]` dans
  `33.45,-7.75,33.70,-7.45`), converti en GeoJSON avec `osmtogeojson`.
- Fichiers bruts conservés ici : `arrondissements_nominatim.json`, `hopitaux.geojson`.
- `arrondissements.geojson` (FeatureCollection) est dérivé du fichier Nominatim
  par `generer_geojson_arrondissements.py` (stdlib) et est lu par le simulateur,
  sans connexion à la base.
- Horodatage OSM des données : voir le champ `osm3s.timestamp_osm_base` des fichiers.

### Niveau administratif utilisé

Trois niveaux coexistent dans OSM à Casablanca :

| Niveau | Signification | Choix |
|---|---|---|
| 8 | commune globale « Casablanca » (+ communes voisines) | trop grossier (1 seul polygone) |
| 9 | préfectures d'arrondissements | intermédiaire |
| **10** | **arrondissements (16)** | **retenu : équivalent communal le plus fin** |

Exemples : Anfa, Hay Hassani, Sidi Moumen, Moulay Rachid, Sidi Othmane,
Ben M'Sick, Sbata, Aïn Chock, Al Fida, Mers Sultan, Roches noires,
Hay Mohammadi, Aïn Sebaâ, Sidi Bernoussi, Maârif, Sidi Belyout.

## Résumé des données chargées

| Indicateur | Valeur |
|---|---|
| Communes (arrondissements) | **16** |
| Surface totale | **216,1 km²** (plausible pour le Casablanca urbain) |
| Type / SRID communes | `MULTIPOLYGON` / 32629, 0 géométrie invalide |
| Hôpitaux | **50** (14 nœuds = Point, 36 polygones → `ST_PointOnSurface`) |
| Type / SRID hôpitaux | `POINT` / 32629, 0 géométrie invalide |
| Hôpitaux sans nom dans OSM | **7** (libellé `Hôpital OSM sans nom (way/<id>)`) |
| Communes `TEST_*` restantes | 0 |
| Hôpitaux `Hopital_test_*` restants | 0 |
| Incidents existants traités | 653 |
| Incidents avec `id_hopital` / `dist_hopital_m` | 653 / 653 |
| Incidents rattachés à un arrondissement | **365 / 653 = 55,9 %** |
| Incidents hors commune | **288 / 653 = 44,1 %** |
| Affectations recalculées | 1 959 = 653 × 3, 0 inversion de distance |

Emprise des 16 arrondissements : lon −7,7521 à −7,4571, lat 33,4910 à 33,6437.
Emprise des incidents hors commune : lon −7,7001 à −7,4982, lat 33,4984 à 33,6519.

## Couverture : mesure initiale puis correction

La zone initiale du simulateur (`lon −7.70…−7.50`, `lat 33.50…33.65`)
contenait une part de mer et des zones périurbaines hors des 16
arrondissements : **44 % des incidents tombaient hors de toute commune**
(`id_commune = NULL`). Ce n'était pas une erreur de chargement.

Deux options avaient été proposées sans application :

1. réduire la zone à `lon −7.68…−7.58`, `lat 33.53…33.61` (rejetée : la côte
   est en diagonale, ce rectangle garderait de la mer) ;
2. tirer les points à l'intérieur des arrondissements.

**L'option 2 a depuis été appliquée sur demande explicite** : voir
`../simulateur/README.md`. Le simulateur tire désormais incidents et
ambulances dans les polygones OSM (intersectés avec le filtre du job Spark,
non modifié). Après relance, 9/9 nouveaux incidents ont un `id_commune` réel
et 50/50 ambulances sont dans un arrondissement.

Les incidents antérieurs à cette relance (812 au total) sont **conservés** :
les anciens points hors commune restent visibles dans l'historique. Aucune
suppression n'a été faite ; un nettoyage éventuel de l'historique doit être
décidé séparément, avec sauvegarde préalable.

## Régénération reproductible

```bash
cd ~/projet-ambulances

# 1) Sauvegarde AVANT modification (déjà faite)
docker exec postgis-ambulances pg_dump -U postgres -d ambulances_casablanca \
  -t public.communes -t public.hopitaux -t public.incidents -t public.affectations \
  -Fc > sql/sauvegarde_avant_donnees_reelles.dump

# 2) Arrêter simulateur et job Spark, puis générer et appliquer le SQL
python3 sql/generer_donnees_reelles.py
docker exec -i postgis-ambulances psql -U postgres -d ambulances_casablanca \
  -v ON_ERROR_STOP=1 < sql/donnees_reelles.sql

# 3) Redémarrer le job (il lit les communes au démarrage) et le simulateur
```

Le script SQL est une **transaction unique** : annulation des FK, suppression
des données de test, insertion des vraies données, recalcul `id_commune`
(`ST_Contains`, arrondissement le plus petit contenant le point), rejeu de
`affecter_incident`, puis contrôles de validité avant `COMMIT`.

## Bug réel révélé par les vraies données (et corrigé)

Peu après le redémarrage, le job Spark s'est arrêté sur une erreur PostgreSQL :

```
py4j.Py4JException: An exception was raised by the Python Proxy ...
File "/opt/job/job_ambulances.py", line 200, in ecrire_incidents
  execute_values(cur, ..., template="(%s, %s, %s, %s)")
psycopg2.errors.UndefinedFunction: column "id_commune" is of type integer
  but expression is of type text
```

**Cause** : avec les communes fictives, presque tous les incidents avaient un
`id_commune`. Avec les vrais arrondissements, 44 % des incidents ont
`id_commune = NULL`. Lorsqu'un lot ne contenait **que** des `NULL`, psycopg2 /
PostgreSQL inférait le type `text` pour cette colonne de la clause `VALUES`,
puis refusait l'insertion dans une colonne `integer`.

**Correction** (une ligne, dans `spark/job_ambulances.py`) :

```python
template="(%s, %s, %s::integer, %s)",  # au lieu de "(%s, %s, %s, %s)"
```

Le job a été relancé depuis les checkpoints (non effacés) : reprise sans doublon
et aucun incident perdu. Ce bug n'était pas visible avec les données de test :
c'est la mise à jour des vraies données qui l'a déclenché.

## Vérification en direct après redémarrage

```
Communes chargees : 16
[incidents batch 523] recus=1 avec_commune=0 insertes=1 affectations=3 knn_ms=2.5
[incidents batch 524] recus=5 avec_commune=4 insertes=5 affectations=15 knn_ms=4.2
[incidents batch 526] recus=1 avec_commune=1 insertes=1 affectations=3 knn_ms=3.2
aucune_erreur
```

État final : **666 incidents, 374 avec commune, 666 avec hôpital, 1 998
affectations (= 666 × 3)**. Le lot 523 montre bien qu'un incident sans commune
est maintenant inséré sans erreur.

Le job n'a eu besoin que de ce cast explicite + un redémarrage pour recharger
la nouvelle liste de communes depuis PostGIS.
