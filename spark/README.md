# Étape Spark + Sedona — commandes et versions

> Les vraies communes (arrondissements OSM `admin_level=10`) et les vrais
> hôpitaux OSM ont remplacé les données de test : voir `../donnees/README.md`
> (source, licence ODbL, résumé des contrôles et commandes de régénération).
> Le job a été corrigé à cette occasion : le `template` `execute_values` des
> incidents utilise désormais `%s::integer` pour `id_commune`. Sans ce cast, un
> lot ne contenant que des `id_commune = NULL` (44 % des incidents avec les
> vrais arrondissements) échouait avec `integer` vs `text`. Il faut redémarrer
> le job pour qu'il recharge les communes au démarrage.

## Versions retenues (vérifiées sur la documentation officielle)

Sources :
- https://sedona.apache.org/latest/setup/platform/ (matrice Spark / Scala / Java / Python)
- https://sedona.apache.org/latest/setup/maven-coordinates/ (artefacts shaded)
- https://sedona.apache.org/latest/api/sql/CRS-Transformation/ (ordre des axes)
- https://sedona.apache.org/latest/setup/install-python/ (API `SedonaContext`)

| Composant | Version | Remarque |
|---|---|---|
| Image Spark | `apache/spark:3.5.6-scala2.12-java11-python3-ubuntu` | Java 11 + Scala 2.12 + Python 3.8.10 |
| Spark / Scala | 3.5.6 / 2.12 | Sedona 1.9.1 déclare le support de Spark 3.5 |
| Java | Temurin 11.0.27 | Requis pour Spark 3.4/3.5 (Java 17 est pour Spark 4.x) |
| Python (conteneur) | 3.8.10 | Sedona 1.9.1 testé sur 3.7–3.10 ; l'hôte est en 3.14, donc non utilisé |
| Apache Sedona | 1.9.1 | |
| `sedona-spark-shaded-3.5_2.12` | 1.9.1 | JAR shaded (recommandé par la doc) |
| `geotools-wrapper` | 1.9.1-33.5 | Prévu par le brief ; `ST_Transform` vectoriel utilise `proj4sedona` (`spark.sedona.crs.geotools=none`) |
| `spark-sql-kafka-0-10_2.12` | 3.5.6 | + `spark-token-provider`, `kafka-clients` 3.4.1, `commons-pool2` 2.11.1, `spark-tags` |
| JDBC PostgreSQL | 42.7.7 | |
| `apache-sedona` (Python) | 1.9.1 | + `pandas` 2.0.3 (importé par Sedona) |
| `psycopg2-binary` | 2.9.10 | Dernière version compatible Python 3.8 |

## Réseau

`kafka-ambulances`, `postgis-ambulances` et `pgadmin-ambulances` étaient déjà attachés à
`projet-ambulances_default` : aucun `docker network connect` n'a été nécessaire.

```bash
docker network inspect projet-ambulances_default --format '{{range .Containers}}{{.Name}} {{end}}'
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:5051/   # 302 = pgAdmin OK
```

## Construction et démarrage

```bash
cd ~/projet-ambulances
docker compose build spark          # construit uniquement l'image Spark
docker compose up -d spark          # démarre uniquement le conteneur spark-ambulances
```

## Test Sedona seul (avant streaming)

Valeur de référence dans PostGIS :

```bash
docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -tAc \
  "SELECT ST_AsText(ST_Transform(ST_SetSRID(ST_MakePoint(-7.62,33.57),4326),32629));"
# POINT(628083.4015571038 3715333.117558999)
```

Dans Spark :

```bash
docker exec spark-ambulances /opt/spark/bin/spark-submit --master 'local[1]' /opt/job/test_sedona.py
# POINT (628083.4015571038 3715333.117558999)  -> identique
```

L'ordre des axes est donc bien **lon puis lat** dans Sedona 1.9.1 (confirmé par la doc).

> À noter : le brief annonçait `X ≈ 200 000–300 000`. Pour l'UTM 29N, les valeurs
> correctes sont `X ≈ 620 000–640 000` ; la plage du brief est erronée.

## Communes de test

```bash
docker exec -i postgis-ambulances psql -U postgres -d ambulances_casablanca < spark/sql/communes_test.sql
```

4 rectangles `TEST_*` en MultiPolygon 32629. Le job n'aura aucune modification à faire
quand les vraies communes remplaceront ces données de test.

## Lancement du pipeline

Terminal 1 — simulateur (depuis l'hôte, shell fish) :

```fish
cd ~/projet-ambulances/simulateur
source venv/bin/activate.fish
python simulateur.py
```

Terminal 2 — job Spark :

```bash
cd ~/projet-ambulances
docker exec -d spark-ambulances sh -c \
  '/opt/spark/bin/spark-submit --master "local[2]" /opt/job/job_ambulances.py > /tmp/job.log 2>&1'
docker exec spark-ambulances tail -f /tmp/job.log
```

Arrêt du job : `docker exec spark-ambulances pkill -f job_ambulances.py`.
Les checkpoints sont dans le volume `projet-ambulances_spark_checkpoints`
(`/opt/spark/checkpoints/positions` et `/opt/spark/checkpoints/incidents`).

## Vérifications PostGIS

```bash
docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -c \
 "SELECT (SELECT count(*) FROM positions_ambulances) AS positions,
         (SELECT count(*) FROM incidents) AS incidents;"

docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -c \
 "SELECT id_ambulance, statut, derniere_maj, ST_AsText(geom) FROM ambulances ORDER BY derniere_maj DESC LIMIT 5;"

docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -c \
 "SELECT Find_SRID('public','ambulances','geom'), min(ST_X(geom)), max(ST_X(geom)),
         min(ST_Y(geom)), max(ST_Y(geom)) FROM ambulances;"

docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -c \
 "SELECT id_incident, gravite, id_commune, ST_AsText(geom) FROM incidents ORDER BY id_incident DESC LIMIT 5;"

# KNN du cours
docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -c \
 "SELECT id_ambulance,
         ST_Distance(geom, ST_Transform(ST_SetSRID(ST_MakePoint(-7.62,33.57),4326),32629)) AS dist_m
  FROM ambulances
  ORDER BY geom <-> ST_Transform(ST_SetSRID(ST_MakePoint(-7.62,33.57),4326),32629)
  LIMIT 3;"
```

## Choix techniques à présenter

- **`psycopg2` dans `foreachBatch` plutôt qu'une table de staging** : les lots font
  ~50 positions, la géométrie est construite par `ST_GeomFromText(wkt, 32629)` côté
  PostGIS, et Spark JDBC ne sait pas écrire un type `GEOMETRY`. Cela évite une table
  temporaire et un SQL de rapatriement supplémentaire.
- **Idempotence** : `ON CONFLICT` pour `ambulances`, `NOT EXISTS (id_ambulance, ts)`
  pour l'historique et `NOT EXISTS (date_heure, gravite, geom)` pour les incidents.
  Un redémarrage depuis le checkpoint ne duplique rien.
- **Robustesse** : schéma JSON explicite, filtrage des messages invalides et des
  statuts hors `libre/occupee`, `checkpointLocation` distinct par flux,
  `stopGracefullyOnShutdown=true`.
- **Performance** : `trigger` de 5 s pour regrouper les ticks du simulateur,
  communes broadcastées pour la jointure `ST_Contains`, jointure externe gauche
  pour garder `id_commune = NULL` hors commune.

## Étape KNN automatique (table `affectations`)

Script unique : `sql/affectation.sql` (contrainte `UNIQUE`, fonction
`affecter_incident`, rattrapage, vue `v_affectations_geo`). Il est relançable.

```bash
cd ~/projet-ambulances
docker exec -i postgis-ambulances psql -U postgres -d ambulances_casablanca < sql/affectation.sql

# Idempotence : deux appels sur le même incident -> toujours 3 lignes
docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -c \
 "SELECT affecter_incident(1); SELECT affecter_incident(1);
  SELECT count(*) FROM affectations WHERE id_incident=1;"

# Contrôle KNN indépendant (requête écrite à la main)
docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -c \
 "SELECT i.id_incident, k.id_ambulance, ST_Distance(a.geom,i.geom) distance_m
  FROM incidents i
  CROSS JOIN LATERAL (SELECT a.id_ambulance FROM ambulances a
                      WHERE a.statut='libre'
                      ORDER BY a.geom <-> i.geom LIMIT 3) k
  JOIN ambulances a ON a.id_ambulance=k.id_ambulance
  WHERE i.id_incident=1 ORDER BY distance_m;"

# Vue pour Leaflet
docker exec postgis-ambulances psql -U postgres -d ambulances_casablanca -c \
 "SELECT id_incident, rang, id_ambulance, distance_m, incident_lon, incident_lat,
         ambulance_lon, ambulance_lat FROM v_affectations_geo LIMIT 5;"
```

Le job Spark a été modifié : l'insert des incidents renvoie les `id_incident`
créés, puis `affecter_incident(id)` est appelé dans la même transaction. Log par lot :
`[incidents batch N] recus=... avec_commune=... insertes=... affectations=... knn_ms=...`.

Relance (les checkpoints sont conservés, reprise sans doublon) :

```bash
docker exec spark-ambulances pkill -f job_ambulances.py
docker exec -d spark-ambulances sh -c \
  '/opt/spark/bin/spark-submit --master "local[2]" /opt/job/job_ambulances.py > /tmp/job_knn.log 2>&1'
docker exec spark-ambulances tail -f /tmp/job_knn.log
```

Choix et limites à présenter :

- Tri KNN avec `ORDER BY geom <-> point` (index GiST) ; `ST_Distance` uniquement
  pour la valeur affichée dans `distance_m`.
- Idempotence : `DELETE` des affectations de l'incident puis réinsertion, protégée
  par `UNIQUE (id_incident, rang)` ; l'appel depuis Spark ne concerne que les
  incidents réellement insérés (`RETURNING id_incident`).
- Cas limites : moins de 3 ambulances libres → moins de 3 lignes ; aucun hôpital →
  `id_hopital` et `dist_hopital_m` restent NULL ; incident inexistant → retour 0.
- **Le statut des ambulances n'est pas modifié ici** : le simulateur l'envoie et Spark
  le réécrit en continu. Le KNN filtre simplement `statut = 'libre'` au moment du calcul.
- Distance à vol d'oiseau, pas distance routière. Hôpitaux et communes restent fictifs.
- Avec seulement 50 ambulances, `EXPLAIN` peut montrer un parcours séquentiel au lieu
  de l'index GiST : c'est normal, la preuve d'utilisation de l'index se fera sur un
  gros volume (étape suivante). `enable_seqscan` n'a pas été désactivé.
- Temps mesuré : ~0,37 ms par incident en moyenne sur 84 appels (après warm-up).

### Diff expliqué de `spark/job_ambulances.py`

Trois changements, limités à `ecrire_incidents()` et à l'import `time` :

1. `import time` ajouté pour mesurer le temps du KNN dans le log.
2. Le `INSERT INTO incidents ...` reçoit `RETURNING id_incident` : on ne calcule
   donc que pour les incidents **réellement créés** par ce lot (les doublons
   filtrés par `NOT EXISTS` ne sont pas retraités).
3. Boucle `SELECT affecter_incident(%s)` sur ces identifiants, dans la **même
   connexion et la même transaction** que l'insert, puis log enrichi :
   `affectations=N knn_ms=X.X`. `COMMIT` unique : si le KNN échoue, l'insert est
   annulé aussi. Le flux `positions`, les schémas et les `checkpointLocation`
   sont inchangés.

### Résultats des vérifications (à présenter)

Critère 2 — idempotence sur l'incident de test :

```
avant=3 | appel_1=3 | appel_2=3 | apres=3     -- aucun doublon
```

Critère 3 — couverture et ordre des distances après rattrapage :

```
n_aff=3 -> 84 incidents ; 84/84 avec id_hopital et dist_hopital_m
252 rangs vérifiés, 0 inversion
```

Critère 3 — contrôle indépendant (3 incidents tirés au hasard, requête
`CROSS JOIN LATERAL ... ORDER BY geom <-> ... LIMIT 3` écrite à la main) :

```
id_incident | rang | manuel | fonction | ecart_m
          1 |    1 |     23 |       23 | 0.000000
          1 |    2 |     35 |       35 | 0.000000
          1 |    3 |      5 |        5 | 0.000000
         16 |    1 |     43 |       43 | 0.000000
         16 |    2 |     31 |       31 | 0.000000
         16 |    3 |     36 |       36 | 0.000000
         42 |    1 |      9 |        9 | 0.000000
         42 |    2 |     32 |       32 | 0.000000
         42 |    3 |     19 |       19 | 0.000000
252 affectations, 0 ambulance non libre
```

Critère 5 — automatique avec simulateur + job en marche :

```
avant : incidents=84  affectations=252
après : incidents=86  affectations=258
[incidents batch 54] ... insertes=1 affectations=3 knn_ms=4.7
[incidents batch 55] ... insertes=1 affectations=3 knn_ms=9.7
```

Critère 6 — redémarrage du job (checkpoints conservés) :

```
avant arrêt : 92 | 276 | 22050
après relance: 92 | 276 | 22050     -- aucun doublon, aucune erreur
```

Critère 7 — vue `v_affectations_geo` (degrés, bien ~-7.6 / 33.5) :

```
id_incident | rang | id_ambulance | distance_m | inc_lon | inc_lat
         93 |    1 |           16 |     1988.6 | -7.5364 | 33.5512
         93 |    2 |           18 |     2346.8 | -7.5364 | 33.5512
         93 |    3 |           22 |     2537.9 | -7.5364 | 33.5512
```

Cas limites (tests en `BEGIN ... ROLLBACK`, aucune donnée modifiée) :

```
2 ambulances libres seulement -> nb_affectes=2, rangs 1 et 2, 0 non-libre
apres ROLLBACK                 -> 3 affectations restaurees
0 hopital                      -> nb_affectes=3, id_hopital=NULL, dist=NULL
apres ROLLBACK                 -> 5 hopitaux, id_hopital et distance restaures
incident 999999                -> retour 0, 0 affectation creee
```

À noter : la première tentative de test « 0 hôpital » a échoué sur
`incidents_id_hopital_fkey` : PostgreSQL interdit de supprimer un hôpital encore
référencé par un incident. C'est le comportement attendu (intégrité référentielle),
pas un bug de la fonction. Le test a été rejoué après avoir mis `id_hopital` à NULL
dans la transaction.
