#!/usr/bin/env python3
"""Génère sql/donnees_reelles.sql à partir des GeoJSON OSM sauvegardés dans donnees/.

Stdlib uniquement. Sources :
- arrondissements : Nominatim (OSM), admin_level=10, geometries via polygon_geojson
- hôpitaux : Overpass API (OSM), amenity=hospital, converti avec osmtogeojson

Licence : © contributeurs OpenStreetMap, disponible sous licence ODbL.
"""
import json
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent
ARRONDISSEMENTS = json.loads((BASE / "donnees" / "arrondissements_nominatim.json").read_text())
HOPITAUX = json.loads((BASE / "donnees" / "hopitaux.geojson").read_text())


def dollar(text):
    """Littéral SQL dollar-quoté, robuste aux apostrophes et aux accents."""
    tag = "$osm$"
    assert tag not in text
    return tag + text + tag


def nom_commune(e):
    return e.get("display_name", "").split(",")[0].strip() or f"Arrondissement OSM {e['osm_id']}"


def nom_hopital(f):
    p = f.get("properties", {})
    for cle in ("name", "name:fr", "name:en", "name:ar"):
        if p.get(cle):
            return p[cle]
    return f"Hôpital OSM sans nom ({f['id']})"


lignes = [
    "-- Généré par sql/generer_donnees_reelles.py — NE PAS ÉDITER À LA MAIN.",
    "-- Données : © contributeurs OpenStreetMap, licence ODbL.",
    "-- Communes = arrondissements OSM admin_level=10 (16 objets).",
    "-- Hôpitaux = amenity=hospital (50 objets, 14 points et 36 polygones).",
    "BEGIN;",
    "",
    "-- 1) On annule d'abord les références vers les tables qui vont être vidées.",
    "UPDATE incidents SET id_hopital = NULL, dist_hopital_m = NULL;",
    "UPDATE incidents SET id_commune = NULL;",
    "",
    "-- 2) Les affectations sont recalculées par affecter_incident() plus bas.",
    "DELETE FROM affectations;",
    "DELETE FROM communes WHERE nom LIKE 'TEST_%';",
    "DELETE FROM hopitaux  WHERE nom LIKE 'Hopital_test_%';",
    "",
    "-- 3) Vraies communes (arrondissements) : 4326 -> 32629, MULTIPOLYGON valide.",
]

for e in ARRONDISSEMENTS:
    geom = json.dumps(e["geojson"], ensure_ascii=False, separators=(",", ":"))
    lignes.append(
        "INSERT INTO communes (nom, geom) VALUES (\n"
        f"    {dollar(nom_commune(e))},\n"
        f"    ST_Multi(ST_MakeValid(ST_Transform(ST_GeomFromGeoJSON({dollar(geom)}), 32629)))\n"
        ");"
    )

lignes += [
    "",
    "-- 4) Vrais hôpitaux : Point direct, ou ST_PointOnSurface si la source est un polygone.",
]
for f in HOPITAUX["features"]:
    geom = json.dumps(f["geometry"], ensure_ascii=False, separators=(",", ":"))
    lignes.append(
        "INSERT INTO hopitaux (nom, geom) VALUES (\n"
        f"    {dollar(nom_hopital(f))},\n"
        f"    ST_Transform(\n"
        f"        CASE WHEN GeometryType(ST_GeomFromGeoJSON({dollar(geom)})) = 'POINT' "
        f"THEN ST_GeomFromGeoJSON({dollar(geom)}) "
        f"ELSE ST_PointOnSurface(ST_GeomFromGeoJSON({dollar(geom)})) END,\n"
        f"        32629)\n"
        ");"
    )

lignes += [
    "",
    "-- 5) Rattachement des incidents existants à l'arrondissement le plus fin",
    "--    (le plus petit contenant l'incident, pour éviter les chevauchements).",
    "UPDATE incidents i",
    "SET id_commune = (",
    "    SELECT c.id_commune FROM communes c",
    "    WHERE ST_Contains(c.geom, i.geom)",
    "    ORDER BY ST_Area(c.geom) LIMIT 1",
    ");",
    "",
    "-- 6) Recalcul des KNN (3 affectations + hôpital le plus proche).",
    "DO $$",
    "DECLARE r RECORD; nb integer := 0;",
    "BEGIN",
    "    FOR r IN SELECT id_incident FROM incidents ORDER BY id_incident LOOP",
    "        PERFORM affecter_incident(r.id_incident);",
    "        nb := nb + 1;",
    "    END LOOP;",
    "    RAISE NOTICE 'KNN recalculé pour % incidents', nb;",
    "END $$;",
    "",
    "-- 7) Contrôles : la transaction échoue si une géométrie est invalide.",
    "DO $$",
    "BEGIN",
    "    IF EXISTS (SELECT 1 FROM communes WHERE NOT ST_IsValid(geom)",
    "               OR ST_SRID(geom) <> 32629 OR GeometryType(geom) <> 'MULTIPOLYGON') THEN",
    "        RAISE EXCEPTION 'communes invalides';",
    "    END IF;",
    "    IF EXISTS (SELECT 1 FROM hopitaux WHERE NOT ST_IsValid(geom)",
    "               OR ST_SRID(geom) <> 32629 OR GeometryType(geom) <> 'POINT') THEN",
    "        RAISE EXCEPTION 'hopitaux invalides';",
    "    END IF;",
    "END $$;",
    "",
    "COMMIT;",
    "",
    "SELECT (SELECT count(*) FROM communes) communes,",
    "       (SELECT count(*) FROM hopitaux) hopitaux,",
    "       (SELECT count(*) FROM incidents WHERE id_commune IS NOT NULL) incidents_rattaches,",
    "       (SELECT count(*) FROM incidents WHERE id_hopital IS NOT NULL) incidents_avec_hopital,",
    "       (SELECT count(*) FROM affectations) affectations;",
]

sortie = BASE / "sql" / "donnees_reelles.sql"
sortie.write_text("\n".join(lignes) + "\n", encoding="utf-8")
print(f"{sortie} : {len(ARRONDISSEMENTS)} communes, {len(HOPITAUX['features'])} hôpitaux")
