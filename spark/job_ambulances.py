"""Spark Structured Streaming + Sedona : Kafka -> PostGIS.

Deux flux independants, chacun avec son checkpoint :
  - positions_ambulances -> mise a jour de ambulances + historique positions_ambulances
  - incidents           -> jointure spatiale avec communes + table incidents

Les coordonnees arrivent en EPSG:4326 (lon, lat) et sont reprojetees en EPSG:32629
par Sedona. Spark JDBC ne sait pas ecrire un type GEOMETRY : on passe donc le WKT
en texte a psycopg2, et PostGIS construit la geometrie avec ST_GeomFromText(wkt, 32629).
Les lots sont petits (~50 lignes), donc psycopg2 est suffisant et plus simple
qu'une table de staging.
"""

import os
import time

import psycopg2
from psycopg2.extras import execute_values
from pyspark.sql import functions as F
from pyspark.sql.types import (
    DoubleType,
    IntegerType,
    StringType,
    StructField,
    StructType,
)
from sedona.spark import SedonaContext

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
KAFKA_BOOTSTRAP = "kafka:9092"
TOPIC_POSITIONS = "positions_ambulances"
TOPIC_INCIDENTS = "incidents"

PG_HOST = os.getenv("PG_HOST", "postgis-ambulances")
PG_PORT = int(os.getenv("PG_PORT", "5432"))
PG_DB = os.getenv("PG_DB", "ambulances_casablanca")
PG_USER = os.getenv("PG_USER", "postgres")
PG_PASSWORD = os.environ["PG_PASSWORD"]

CHECKPOINTS = "/opt/spark/checkpoints"
TRIGGER = "5 seconds"

LON_MIN, LON_MAX = -7.70, -7.50
LAT_MIN, LAT_MAX = 33.50, 33.65
SRID = 32629

POSITION_SCHEMA = StructType(
    [
        StructField("id_ambulance", IntegerType()),
        StructField("statut", StringType()),
        StructField("lon", DoubleType()),
        StructField("lat", DoubleType()),
        StructField("ts", StringType()),
    ]
)
INCIDENT_SCHEMA = StructType(
    [
        StructField("gravite", IntegerType()),
        StructField("lon", DoubleType()),
        StructField("lat", DoubleType()),
        StructField("ts", StringType()),
    ]
)
# ---------------------------------------------------------------------------


def connexion_pg():
    return psycopg2.connect(
        host=PG_HOST,
        port=PG_PORT,
        dbname=PG_DB,
        user=PG_USER,
        password=PG_PASSWORD,
    )


def lire_kafka(spark, topic, schema):
    """Lit un topic, parse le JSON avec un schema explicite et rejette le bruit."""
    brut = (
        spark.readStream.format("kafka")
        .option("kafka.bootstrap.servers", KAFKA_BOOTSTRAP)
        .option("subscribe", topic)
        .option("startingOffsets", "earliest")
        .option("failOnDataLoss", "false")
        .load()
        .select(F.col("value").cast("string").alias("json"))
    )
    parse = brut.withColumn("payload", F.from_json(F.col("json"), schema)).select("payload.*")

    # Un JSON invalide donne un payload null ; un statut hors CHECK est rejete.
    valide = (
        F.col("id_ambulance").isNotNull()
        if topic == TOPIC_POSITIONS
        else F.col("gravite").isNotNull()
    )
    valide = (
        valide
        & F.col("lon").isNotNull()
        & F.col("lat").isNotNull()
        & F.col("ts").isNotNull()
        & F.col("lon").between(LON_MIN, LON_MAX)
        & F.col("lat").between(LAT_MIN, LAT_MAX)
    )
    if topic == TOPIC_POSITIONS:
        valide = valide & F.col("statut").isin("libre", "occupee")
    else:
        valide = valide & F.col("gravite").between(1, 3)

    return parse.filter(valide)


def ajouter_geometrie(df):
    """Cree le point 4326 puis le reprojette en 32629 avec Sedona."""
    return (
        df.withColumn("geom4326", F.expr("ST_SetSRID(ST_Point(lon, lat), 4326)"))
        .withColumn(
            "geom32629",
            F.expr(
                "ST_Transform(geom4326, 'EPSG:4326', 'EPSG:32629')"
            ),
        )
        .withColumn("wkt", F.expr("ST_AsText(geom32629)"))
    )


def ecrire_positions(batch_df, batch_id):
    lignes = batch_df.select("id_ambulance", "statut", "ts", "wkt").collect()
    if not lignes:
        print(f"[positions batch {batch_id}] aucun message valide")
        return

    # Une seule ligne par ambulance : la plus recente du lot.
    recentes = {}
    for lig in lignes:
        courante = recentes.get(lig["id_ambulance"])
        if courante is None or lig["ts"] > courante["ts"]:
            recentes[lig["id_ambulance"]] = lig

    conn = connexion_pg()
    try:
        with conn.cursor() as cur:
            execute_values(
                cur,
                """
                INSERT INTO ambulances (id_ambulance, statut, derniere_maj, geom)
                VALUES %s
                ON CONFLICT (id_ambulance) DO UPDATE
                    SET statut = EXCLUDED.statut,
                        derniere_maj = EXCLUDED.derniere_maj,
                        geom = EXCLUDED.geom
                """,
                [
                    (a["id_ambulance"], a["statut"], a["ts"], a["wkt"])
                    for a in recentes.values()
                ],
                template="(%s, %s, %s, ST_GeomFromText(%s, 32629))",
                page_size=len(recentes),
            )
            upsertes = cur.rowcount

            execute_values(
                cur,
                """
                INSERT INTO positions_ambulances (id_ambulance, ts, geom)
                SELECT v.id_ambulance, v.ts::timestamptz, ST_GeomFromText(v.wkt, 32629)
                FROM (VALUES %s) AS v(id_ambulance, ts, wkt)
                WHERE NOT EXISTS (
                    SELECT 1 FROM positions_ambulances p
                    WHERE p.id_ambulance = v.id_ambulance
                      AND p.ts = v.ts::timestamptz
                )
                """,
                [(l["id_ambulance"], l["ts"], l["wkt"]) for l in lignes],
                template="(%s, %s, %s)",
                page_size=len(lignes),
            )
            inserts = cur.rowcount
        conn.commit()
        print(
            f"[positions batch {batch_id}] recues={len(lignes)} "
            f"ambulances_maj={upsertes} historique_insere={inserts}"
        )
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def ecrire_incidents(batch_df, batch_id):
    lignes = batch_df.select("gravite", "ts", "id_commune", "wkt").collect()
    if not lignes:
        print(f"[incidents batch {batch_id}] aucun message valide")
        return

    conn = connexion_pg()
    try:
        with conn.cursor() as cur:
            execute_values(
                cur,
                """
                INSERT INTO incidents (date_heure, gravite, id_commune, geom)
                SELECT v.ts::timestamptz, v.gravite, v.id_commune,
                       ST_GeomFromText(v.wkt, 32629)
                FROM (VALUES %s) AS v(ts, gravite, id_commune, wkt)
                WHERE NOT EXISTS (
                    SELECT 1 FROM incidents i
                    WHERE i.date_heure = v.ts::timestamptz
                      AND i.gravite = v.gravite
                      AND i.geom = ST_GeomFromText(v.wkt, 32629)
                )
                RETURNING id_incident
                """,
                [
                    (l["ts"], l["gravite"], l["id_commune"], l["wkt"])
                    for l in lignes
                ],
                # Cast explicite : un lot ne contenant que des id_commune NULL
                # ferait sinon inférer le type text à la colonne VALUES.
                template="(%s, %s, %s::integer, %s)",
                page_size=len(lignes),
            )
            nouveaux_ids = [ligne[0] for ligne in cur.fetchall()]
            inserts = len(nouveaux_ids)

            # KNN automaticque dans PostGIS, dans la meme transaction.
            t_knn = time.perf_counter()
            affectations = 0
            for id_incident in nouveaux_ids:
                cur.execute("SELECT affecter_incident(%s)", (id_incident,))
                affectations += cur.fetchone()[0]
            knn_ms = (time.perf_counter() - t_knn) * 1000
        conn.commit()
        avec_commune = sum(l["id_commune"] is not None for l in lignes)
        print(
            f"[incidents batch {batch_id}] recus={len(lignes)} "
            f"avec_commune={avec_commune} insertes={inserts} "
            f"affectations={affectations} knn_ms={knn_ms:.1f}"
        )
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def main():
    config = (
        SedonaContext.builder()
        .appName("AmbulancesCasablanca")
        .config("spark.sql.shuffle.partitions", "2")
        .config("spark.streaming.stopGracefullyOnShutdown", "true")
        .config("spark.sedona.crs.geotools", "none")
        .config("sedona.join.optimizationmode", "none")
        .getOrCreate()
    )
    spark = SedonaContext.create(config)
    spark.sparkContext.setLogLevel("WARN")

    # Communes lues au demarrage : les vraies donnees pourront remplacer les
    # communes de test sans modifier ce job.
    communes = (
        spark.read.format("jdbc")
        .option("url", f"jdbc:postgresql://{PG_HOST}:{PG_PORT}/{PG_DB}")
        .option("user", PG_USER)
        .option("password", PG_PASSWORD)
        .option("driver", "org.postgresql.Driver")
        .option(
            "dbtable",
            "(SELECT id_commune, nom, ST_AsText(geom) AS wkt FROM communes) AS c",
        )
        .load()
        .withColumn("commune_geom", F.expr("ST_GeomFromText(wkt, 32629)"))
        .select("id_commune", "nom", "commune_geom")
    )
    print(f"Communes chargees : {communes.count()}")

    positions = ajouter_geometrie(lire_kafka(spark, TOPIC_POSITIONS, POSITION_SCHEMA))
    incidents = ajouter_geometrie(lire_kafka(spark, TOPIC_INCIDENTS, INCIDENT_SCHEMA))

    # Jointure externe gauche : un incident hors commune garde id_commune = NULL.
    incidents_localises = (
        incidents.join(
            F.broadcast(communes),
            F.expr("ST_Contains(commune_geom, geom32629)"),
            "left_outer",
        )
        .select("gravite", "lon", "lat", "ts", "wkt", "id_commune")
    )

    q_pos = (
        positions.writeStream.foreachBatch(ecrire_positions)
        .option("checkpointLocation", f"{CHECKPOINTS}/positions")
        .trigger(processingTime=TRIGGER)
        .start()
    )
    q_inc = (
        incidents_localises.writeStream.foreachBatch(ecrire_incidents)
        .option("checkpointLocation", f"{CHECKPOINTS}/incidents")
        .trigger(processingTime=TRIGGER)
        .start()
    )

    print("Job demarre : positions_ambulances + incidents -> PostGIS")
    q_pos.awaitTermination()
    q_inc.awaitTermination()


if __name__ == "__main__":
    main()
