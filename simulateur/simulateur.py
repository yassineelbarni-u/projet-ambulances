#!/usr/bin/env python3
"""Simulateur de positions d'ambulances et d'incidents -> Kafka.

Chaque tick :
  - chaque ambulance se deplace (marche aleatoire) et publie sa position ;
  - son statut peut changer (2 % par tick) ;
  - un incident est publie avec une probabilite donnee ;
  - flush() puis pause.

Les incidents ET les ambulances sont tires a l'interieur des 16 arrondissements
de Casablanca (GeoJSON OSM, WGS 84 / EPSG:4326) par echantillonnage par rejet.
La zone est intersectee avec le rectangle accepte par le job Spark (RECT_JOB),
qui n'est pas modifie : cela evite que des messages soient silently rejetes.
L'intersection garde 85 % de la surface des arrondissements et les 16
arrondissements restent representes ; comme elle part des polygones OSM, il n'y
a aucun point dans la mer. La conversion en UTM 29N (EPSG:32629) reste faite
par Sedona cote Spark.

Le format des messages Kafka n'a pas change :
  positions_ambulances : id_ambulance, statut, lon, lat, ts
  incidents            : gravite, lon, lat, ts
"""

import json
import random
import time
from datetime import datetime, timezone
from pathlib import Path

from kafka import KafkaProducer
from shapely import make_valid
from shapely.geometry import Point, box, shape
from shapely.ops import unary_union

# ---------------------------------------------------------------------------
# Parametres configurables
# ---------------------------------------------------------------------------
SERVEUR_KAFKA = "localhost:9094"
TOPIC_POSITIONS = "positions_ambulances"
TOPIC_INCIDENTS = "incidents"

NB_AMBULANCES = 50
PAS_DEPLACEMENT_MAX = 0.002       # degrees (~200 m)
PAUSE_ENTRE_TICKS = 2.0           # secondes
PROBABILITE_INCIDENT = 0.2
PART_LIBRES_AU_DEPART = 0.70
PROBABILITE_CHANGEMENT_STATUT = 0.02

GRAVITE_MIN, GRAVITE_MAX = 1, 3
DECIMALES = 6

# La zone n'est plus un rectangle : ce sont les vrais arrondissements OSM.
FICHIER_ARRONDISSEMENTS = (
    Path(__file__).resolve().parent.parent / "donnees" / "arrondissements.geojson"
)
MAX_TENTATIVES = 500              # echantillonnage par rejet

# Le job Spark (non modifie) filtre les messages avec son ancien rectangle.
# On intersecte la zone OSM avec ce rectangle pour qu'aucun message ne soit
# rejete : 85 % de la surface est conservee et les 16 arrondissements restent
# representes. Le resultat reste strictement dans les polygones OSM (pas de mer).
RECT_JOB = (-7.70, 33.50, -7.50, 33.65)
# ---------------------------------------------------------------------------


def extraire_polygones(geom):
    """Garde uniquement les polygons d'une geometrie (possible MultiPolygon)."""
    if geom.is_empty:
        return []
    if geom.geom_type == "Polygon":
        return [geom]
    if hasattr(geom, "geoms"):
        resultat = []
        for morceau in geom.geoms:
            resultat.extend(extraire_polygones(morceau))
        return resultat
    return []


def charger_zone():
    """Lit le GeoJSON OSM et renvoie (polygones, union, bornes WGS84)."""
    donnees = json.loads(FICHIER_ARRONDISSEMENTS.read_text(encoding="utf-8"))
    polygones = []
    rectangle_job = box(*RECT_JOB)
    for entite in donnees["features"]:
        geom = shape(entite["geometry"])
        if not geom.is_valid:
            geom = make_valid(geom)
        for poly in extraire_polygones(geom):
            polygones.extend(extraire_polygones(poly.intersection(rectangle_job)))
    if not polygones:
        raise ValueError(f"Aucun polygone dans {FICHIER_ARRONDISSEMENTS}")
    union = unary_union(polygones)
    return polygones, union, union.bounds


ARRONDISSEMENTS, ZONE, ZONE_BOUNDS = charger_zone()


def dans_zone(lon, lat):
    """Vrai si le point est strictement dans au moins un arrondissement.

    On utilise contains() (et non covers()) pour etre compatible avec le
    ST_Contains() de PostGIS utilise par le job Spark : un point sur une
    frontiere ne doit pas etre accepte.
    """
    point = Point(lon, lat)
    return any(poly.contains(point) for poly in ARRONDISSEMENTS)


def point_aleatoire():
    """Tire un point (lon, lat) dans la zone par echantillonnage par rejet."""
    minx, miny, maxx, maxy = ZONE_BOUNDS
    for _ in range(MAX_TENTATIVES):
        lon = round(random.uniform(minx, maxx), DECIMALES)
        lat = round(random.uniform(miny, maxy), DECIMALES)
        if dans_zone(lon, lat):
            return lon, lat

    # Repli (quasi jamais atteint : ~46 % des tirs tombent dans la zone) :
    # representative_point() est garanti a l'interieur d'un polygone valide.
    for poly in random.sample(ARRONDISSEMENTS, len(ARRONDISSEMENTS)):
        point = poly.representative_point()
        lon, lat = round(point.x, DECIMALES), round(point.y, DECIMALES)
        if dans_zone(lon, lat):
            return lon, lat
    raise RuntimeError("Impossible de tirer un point dans les arrondissements")


def deplacer_ambulance(etat):
    """Marche aleatoire ; si le pas sort de la zone, on reste sur place."""
    nouveau_lon = round(
        etat["lon"] + random.uniform(-PAS_DEPLACEMENT_MAX, PAS_DEPLACEMENT_MAX),
        DECIMALES,
    )
    nouveau_lat = round(
        etat["lat"] + random.uniform(-PAS_DEPLACEMENT_MAX, PAS_DEPLACEMENT_MAX),
        DECIMALES,
    )
    if dans_zone(nouveau_lon, nouveau_lat):
        etat["lon"], etat["lat"] = nouveau_lon, nouveau_lat
    return etat


def horodatage_utc():
    """ISO 8601 UTC, par ex. 2026-11-28T20:30:00+00:00."""
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def initialiser_ambulances():
    """Chaque ambulance garde son id (1..50), sa position et son statut."""
    ambulances = {}
    for id_ambulance in range(1, NB_AMBULANCES + 1):
        lon, lat = point_aleatoire()
        ambulances[id_ambulance] = {
            "lon": lon,
            "lat": lat,
            "statut": (
                "libre"
                if random.random() < PART_LIBRES_AU_DEPART
                else "occupee"
            ),
        }
    return ambulances


def message_position(id_ambulance, etat):
    return {
        "id_ambulance": id_ambulance,
        "statut": etat["statut"],
        "lon": etat["lon"],
        "lat": etat["lat"],
        "ts": horodatage_utc(),
    }


def message_incident():
    lon, lat = point_aleatoire()
    return {
        "gravite": random.randint(GRAVITE_MIN, GRAVITE_MAX),
        "lon": lon,
        "lat": lat,
        "ts": horodatage_utc(),
    }


def main():
    ambulances = initialiser_ambulances()

    producer = KafkaProducer(
        bootstrap_servers=SERVEUR_KAFKA,
        value_serializer=lambda msg: json.dumps(msg, ensure_ascii=False).encode("utf-8"),
        acks="all",
        retries=5,
    )

    print(f"Connecte a Kafka {SERVEUR_KAFKA}")
    print(
        f"{NB_AMBULANCES} ambulances initialisees dans "
        f"{len(ARRONDISSEMENTS)} arrondissements de Casablanca"
    )
    print("Ctrl+C pour arreter proprement.\n")

    tick = 0
    try:
        while True:
            tick += 1
            incident = None

            for id_ambulance, etat in ambulances.items():
                deplacer_ambulance(etat)

                # Changement de statut rare : libre <-> occupee.
                if random.random() < PROBABILITE_CHANGEMENT_STATUT:
                    etat["statut"] = "occupee" if etat["statut"] == "libre" else "libre"

                producer.send(TOPIC_POSITIONS, value=message_position(id_ambulance, etat))

            if random.random() < PROBABILITE_INCIDENT:
                incident = message_incident()
                producer.send(TOPIC_INCIDENTS, value=incident)

            producer.flush()  # on s'assure que tout est livre avant la pause

            print(f"[tick {tick}] {NB_AMBULANCES} positions envoyees dans {TOPIC_POSITIONS}")
            if incident is not None:
                print(
                    f"  -> incident {TOPIC_INCIDENTS} : gravite={incident['gravite']} "
                    f"lon={incident['lon']:.6f} lat={incident['lat']:.6f} ts={incident['ts']}"
                )
            else:
                print("  -> aucun incident ce tick-ci")

            time.sleep(PAUSE_ENTRE_TICKS)

    except KeyboardInterrupt:
        print("\nArret demande (Ctrl+C), fermeture du producer...")
    finally:
        producer.close()
        print("Producer ferme. A bientot.")


if __name__ == "__main__":
    main()
