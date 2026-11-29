#!/usr/bin/env python3
"""Convertit donnees/arrondissements_nominatim.json en GeoJSON FeatureCollection.

Stdlib uniquement. Le fichier produit est lu par le simulateur (sans base de
donnees). Source : © contributeurs OpenStreetMap, licence ODbL.
"""
import json
from pathlib import Path

BASE = Path(__file__).resolve().parent
src = json.loads((BASE / "arrondissements_nominatim.json").read_text(encoding="utf-8"))

features = []
for e in src:
    geom = e.get("geojson")
    if not geom:
        continue
    features.append({
        "type": "Feature",
        "geometry": geom,
        "properties": {
            "osm_id": e.get("osm_id"),
            "nom": e.get("display_name", "").split(",")[0].strip(),
        },
    })

sortie = BASE / "arrondissements.geojson"
sortie.write_text(
    json.dumps({"type": "FeatureCollection", "features": features},
               ensure_ascii=False, indent=1),
    encoding="utf-8",
)
print(f"{sortie} : {len(features)} arrondissements")
