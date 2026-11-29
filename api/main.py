"""API FastAPI — données PostGIS de Casablanca et création d'incidents.

Toutes les requêtes SQL sont paramétrées (%s), aucune concaténation de texte.
Les géométries sont renvoyées en GeoJSON / EPSG:4326 pour Leaflet.

Note de conception : POST /incidents écrit directement dans PostGIS pour une
réponse synchrone à la carte. Les incidents du simulateur passent par Kafka +
Spark. Les deux voies appellent la même fonction SQL affecter_incident().
"""

import json
import os
import time
from datetime import datetime, timezone

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from psycopg.conninfo import make_conninfo
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool
from pydantic import BaseModel, Field

PG_HOST = os.getenv("PG_HOST", "postgis-ambulances")
PG_PORT = os.getenv("PG_PORT", "5432")
PG_DB = os.getenv("PG_DB", "ambulances_casablanca")
PG_USER = os.getenv("PG_USER", "postgres")
PG_PASSWORD = os.environ["PG_PASSWORD"]

CONNINFO = make_conninfo(
    host=PG_HOST,
    port=PG_PORT,
    dbname=PG_DB,
    user=PG_USER,
    password=PG_PASSWORD,
)

# Pool de connexions psycopg 3 : une connexion par requête, réutilisée ensuite.
pool = ConnectionPool(
    CONNINFO,
    min_size=1,
    max_size=8,
    timeout=10,
    kwargs={"row_factory": dict_row},  # psycopg_pool 3.3 : via kwargs
    open=True,
)

app = FastAPI(
    title="API Ambulances Casablanca",
    version="1.0.0",
    description="PostGIS + Sedona → GeoJSON pour la carte Leaflet.",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["http://localhost:5173", "http://127.0.0.1:5173"],
    allow_methods=["GET", "POST"],
    allow_headers=["*"],
)


class IncidentCreate(BaseModel):
    """Validation Pydantic : une erreur de validation donne automatiquement 422."""

    lon: float = Field(
        ge=-7.70, le=-7.50,
        description="Longitude WGS 84 dans l'emprise de Casablanca",
    )
    lat: float = Field(
        ge=33.50, le=33.65,
        description="Latitude WGS 84 dans l'emprise de Casablanca",
    )
    gravite: int = Field(ge=1, le=3, description="Gravité 1, 2 ou 3")


def _feature(geom_texte, proprietes):
    """Construit une Feature GeoJSON à partir du texte renvoyé par ST_AsGeoJSON."""
    return {
        "type": "Feature",
        "geometry": json.loads(geom_texte),
        "properties": proprietes,
    }


def _collection(lignes, fabrique_proprietes):
    return {
        "type": "FeatureCollection",
        "features": [_feature(l["geom"], fabrique_proprietes(l)) for l in lignes],
    }


def _detail_affectation(conn, id_incident):
    """L'incident, son hôpital et ses 3 affectations (via v_affectations_geo)."""
    with conn.cursor() as cur:
        cur.execute(
            """
            SELECT i.id_incident, i.date_heure, i.gravite, i.id_commune,
                   c.nom AS commune,
                   ST_X(ST_Transform(i.geom, 4326)) AS incident_lon,
                   ST_Y(ST_Transform(i.geom, 4326)) AS incident_lat,
                   h.id_hopital, h.nom AS hopital_nom, i.dist_hopital_m,
                   ST_X(ST_Transform(h.geom, 4326)) AS hopital_lon,
                   ST_Y(ST_Transform(h.geom, 4326)) AS hopital_lat
            FROM incidents i
            LEFT JOIN communes c ON c.id_commune = i.id_commune
            LEFT JOIN hopitaux h ON h.id_hopital = i.id_hopital
            WHERE i.id_incident = %s
            """,
            (id_incident,),
        )
        incident = cur.fetchone()
        if incident is None:
            return None

        cur.execute(
            """
            SELECT v.rang, v.id_ambulance, a.statut, v.distance_m,
                   v.ambulance_lon, v.ambulance_lat,
                   ST_AsGeoJSON(v.ligne_4326) AS ligne
            FROM v_affectations_geo v
            JOIN ambulances a ON a.id_ambulance = v.id_ambulance
            WHERE v.id_incident = %s
            ORDER BY v.rang
            """,
            (id_incident,),
        )
        affectations = cur.fetchall()

    hopital = None
    if incident["id_hopital"] is not None:
        hopital = {
            "id_hopital": incident["id_hopital"],
            "nom": incident["hopital_nom"],
            "distance_m": incident["dist_hopital_m"],
            "lon": incident["hopital_lon"],
            "lat": incident["hopital_lat"],
        }

    ambulances = [
        {
            "rang": a["rang"],
            "id_ambulance": a["id_ambulance"],
            "statut": a["statut"],
            "distance_m": a["distance_m"],
            "lon": a["ambulance_lon"],
            "lat": a["ambulance_lat"],
            "ligne": json.loads(a["ligne"]),
        }
        for a in affectations
    ]

    if not ambulances:
        message = "Aucune ambulance libre : aucune affectation possible."
    elif incident["id_commune"] is None:
        message = "Incident hors de toute commune (id_commune = NULL)."
    else:
        message = None

    return {
        "id_incident": incident["id_incident"],
        "date_heure": incident["date_heure"],
        "gravite": incident["gravite"],
        "id_commune": incident["id_commune"],
        "commune": incident["commune"],
        "hors_commune": incident["id_commune"] is None,
        "incident": {
            "lon": incident["incident_lon"],
            "lat": incident["incident_lat"],
        },
        "hopital": hopital,
        "ambulances": ambulances,
        "message": message,
    }


@app.get("/health")
def health():
    """État de l'API et de la connexion à la base."""
    try:
        with pool.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT current_database() AS db, version() AS version")
                row = cur.fetchone()
        return {
            "statut": "ok",
            "base": "ok",
            "base_de_donnees": row["db"],
            "postgres": row["version"].split(",")[0],
            "horodatage": datetime.now(timezone.utc).isoformat(),
        }
    except Exception as exc:
        raise HTTPException(status_code=503, detail=f"Base indisponible : {exc}")


@app.get("/ambulances")
def ambulances():
    """Positions actuelles des ambulances, en GeoJSON."""
    with pool.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT id_ambulance, statut, derniere_maj,
                       ST_AsGeoJSON(ST_Transform(geom, 4326)) AS geom
                FROM ambulances ORDER BY id_ambulance
                """
            )
            lignes = cur.fetchall()
    return _collection(
        lignes,
        lambda l: {
            "id_ambulance": l["id_ambulance"],
            "statut": l["statut"],
            "derniere_maj": l["derniere_maj"],
        },
    )


@app.get("/hopitaux")
def hopitaux():
    """Hôpitaux OSM, en GeoJSON."""
    with pool.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT id_hopital, nom,
                       ST_AsGeoJSON(ST_Transform(geom, 4326)) AS geom
                FROM hopitaux ORDER BY id_hopital
                """
            )
            lignes = cur.fetchall()
    return _collection(
        lignes,
        lambda l: {"id_hopital": l["id_hopital"], "nom": l["nom"]},
    )


@app.get("/communes")
def communes():
    """Arrondissements OSM, géométries simplifiées (100 m en UTM)."""
    with pool.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT id_commune, nom,
                       ST_AsGeoJSON(
                           ST_Transform(ST_Simplify(geom, 100), 4326)
                       ) AS geom
                FROM communes ORDER BY id_commune
                """
            )
            lignes = cur.fetchall()
    return _collection(
        lignes,
        lambda l: {"id_commune": l["id_commune"], "nom": l["nom"]},
    )


@app.get("/incidents")
def incidents(limit: int = Query(default=20, ge=1, le=200)):
    """Derniers incidents, avec le nom de leur arrondissement."""
    with pool.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT i.id_incident, i.date_heure, i.gravite, i.id_commune,
                       c.nom AS commune,
                       ST_AsGeoJSON(ST_Transform(i.geom, 4326)) AS geom
                FROM incidents i
                LEFT JOIN communes c ON c.id_commune = i.id_commune
                ORDER BY i.id_incident DESC LIMIT %s
                """,
                (limit,),
            )
            lignes = cur.fetchall()
    return _collection(
        lignes,
        lambda l: {
            "id_incident": l["id_incident"],
            "date_heure": l["date_heure"],
            "gravite": l["gravite"],
            "id_commune": l["id_commune"],
            "commune": l["commune"],
            "hors_commune": l["id_commune"] is None,
        },
    )


@app.get("/incidents/{id_incident}/affectation")
def affectation(id_incident: int):
    """Détail KNN d'un incident : 3 ambulances, hôpital, distances, coordonnées."""
    with pool.connection() as conn:
        detail = _detail_affectation(conn, id_incident)
    if detail is None:
        raise HTTPException(status_code=404, detail="Incident introuvable")
    return detail


@app.post("/incidents", status_code=201)
def creer_incident(corps: IncidentCreate):
    """Crée un incident depuis la carte et renvoie son affectation complète."""
    debut = time.perf_counter()
    with pool.connection() as conn:
        with conn.transaction():
            with conn.cursor() as cur:
                # 1) INSERT : 4326 -> 32629 côté PostGIS.
                cur.execute(
                    """
                    INSERT INTO incidents (gravite, geom, date_heure)
                    VALUES (
                        %s,
                        ST_Transform(ST_SetSRID(ST_MakePoint(%s, %s), 4326), 32629),
                        now()
                    )
                    RETURNING id_incident
                    """,
                    (corps.gravite, corps.lon, corps.lat),
                )
                id_incident = cur.fetchone()["id_incident"]

                # 2) Rattachement à l'arrondissement le plus petit contenant le point.
                cur.execute(
                    """
                    UPDATE incidents i
                    SET id_commune = (
                        SELECT c.id_commune FROM communes c
                        WHERE ST_Contains(c.geom, i.geom)
                        ORDER BY ST_Area(c.geom) LIMIT 1
                    )
                    WHERE i.id_incident = %s
                    RETURNING id_commune
                    """,
                    (id_incident,),
                )
                id_commune = cur.fetchone()["id_commune"]

                # 3) Même fonction KNN que celle utilisée par le job Spark.
                cur.execute(
                    "SELECT affecter_incident(%s) AS n",
                    (id_incident,),
                )
                nb_affectes = cur.fetchone()["n"]

        detail = _detail_affectation(conn, id_incident)

    duree_ms = round((time.perf_counter() - debut) * 1000, 2)
    detail["duree_ms"] = duree_ms
    print(
        f"POST /incidents id={id_incident} commune={id_commune} "
        f"affectations={nb_affectes} duree_ms={duree_ms}",
        flush=True,
    )
    return detail


@app.get("/stats")
def stats():
    """Compteurs pour le tableau de bord."""
    with pool.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT
                    (SELECT count(*) FROM ambulances WHERE statut = 'libre') AS libres,
                    (SELECT count(*) FROM ambulances WHERE statut = 'occupee') AS occupees,
                    (SELECT count(*) FROM incidents) AS incidents,
                    (SELECT count(*) FROM affectations) AS affectations,
                    (SELECT count(*) FROM positions_ambulances) AS positions,
                    (SELECT count(*) FROM communes) AS communes,
                    (SELECT count(*) FROM hopitaux) AS hopitaux
                """
            )
            return cur.fetchone()
