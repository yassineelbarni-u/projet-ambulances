# Simulateur — tirage dans les vrais arrondissements

## Ce qui a changé

- Le rectangle `lon −7.70…−7.50`, `lat 33.50…33.65` n'est plus utilisé pour
  tirer les points. Le simulateur lit **`donnees/arrondissements.geojson`**
  (16 arrondissements OSM, WGS 84) avec `shapely`, **sans connexion à la base**.
- Incidents : échantillonnage par rejet dans l'union des arrondissements
  (`MAX_TENTATIVES = 500`, repli sur `representative_point()`).
- Ambulances : position initiale dans la zone ; à chaque tick, un pas qui
  sortirait de la zone est rejeté et l'ambulance **reste sur place**.
- Les clés des messages Kafka et tous les paramètres configurables
  (`NB_AMBULANCES`, `PAS_DEPLACEMENT_MAX`, probabilités, etc.) sont inchangés.
- `position_aleatoire()` / `latitude_aleatoire()` / `born()` ont été remplacées
  par `point_aleatoire()`, `dans_zone()` et `deplacer_ambulance()`.

## Contraintes de compatibilité (important)

Le job Spark n'a **pas été modifié** (conforme au mini-brief). Il filtre encore
les messages avec son ancien rectangle. La zone du simulateur est donc :

```
zone = union(arrondissements OSM) ∩ rectangle accepté par Spark
```

- 85 % de la surface des arrondissements est conservée ;
- les **16 arrondissements restent tous représentés** ;
- comme on part des polygones OSM, **aucun point n'est dans la mer** ;
- aucun message n'est rejeté par le filtre du job.

## Installation et test hors ligne

```bash
cd ~/projet-ambulances
python3 donnees/generer_geojson_arrondissements.py   # régénère le GeoJSON (stdlib)
simulateur/venv/bin/pip install -r simulateur/requirements.txt
simulateur/venv/bin/python simulateur/tester_zone.py
```

`shapely==2.2.0` est installé dans le **venv du simulateur** (Python 3.14),
pas dans l'environnement système.

Résultat du test :

```
Zone chargee : 16 arrondissements
Incidents verifies : 1000 / 1000 dans la zone
Deplacements verifies : 50000 / 1000 ticks
OK : tous les points sont dans au moins un arrondissement
```

## Vérification après redémarrage (simulateur seul)

Dernier `id_incident` avant relance : 812. Après relance :

| Contrôle | Résultat |
|---|---|
| Nouveaux incidents | 9, **tous avec `id_commune`**, 0 `NULL` |
| Affectations des nouveaux incidents | 3 par incident |
| Ambulances dans un arrondissement | **50 / 50** |
| Positions récentes (30 s) dans un arrondissement | **650 / 650** |
| Logs Spark | 0 erreur ; PID du job inchangé (91442/91448/91501) |
| Checkpoints / base / job | non touchés |

Les incidents antérieurs à la relance (812 au total, dont ceux hors commune)
sont **conservés** : aucune suppression n'a été effectuée.
