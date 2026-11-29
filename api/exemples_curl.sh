#!/usr/bin/env bash
# Exemples curl — API FastAPI (Brief 3). Base : http://localhost:8000
set -u
API="http://localhost:8000"

echo "--- documentation et sante ---"
curl -s "$API/docs" | head -c 120; echo
curl -s "$API/health"; echo
curl -s "$API/stats"; echo

echo "--- collections GeoJSON ---"
curl -s "$API/ambulances" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("ambulances:",len(d["features"]))'
curl -s "$API/hopitaux"  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("hopitaux:",len(d["features"]))'
curl -s "$API/communes"  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("communes:",len(d["features"]))'
curl -s "$API/incidents?limit=5" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("incidents:",len(d["features"]))'

echo "--- creer un incident dans le arrondissement Ben M'Sick ---"
curl -s -X POST "$API/incidents" \
  -H 'Content-Type: application/json' \
  -d '{"lon":-7.582058,"lat":33.554849,"gravite":2}' \
  | tee /tmp/incident_cree.json | python3 -c 'import json,sys; d=json.load(sys.stdin); print("id:",d["id_incident"],"commune:",d["commune"],"ambulances:",len(d["ambulances"]),"ms:",d["duree_ms"])'

ID=$(python3 -c 'import json; print(json.load(open("/tmp/incident_cree.json"))["id_incident"])')
echo "--- detail de l'affectation $ID ---"
curl -s "$API/incidents/$ID/affectation" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("hopital:",d["hopital"]["nom"],"rangs:",[a["rang"] for a in d["ambulances"]])'

echo "--- point dans l'emprise mais hors commune (accepte) ---"
curl -s -X POST "$API/incidents" -H 'Content-Type: application/json' \
  -d '{"lon":-7.695,"lat":33.645,"gravite":1}' \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("hors_commune:",d["hors_commune"],"message:",d["message"])'

echo "--- entrees invalides : attendu HTTP 422 ---"
for BODY in \
  '{"lon":-7.9,"lat":33.56,"gravite":1}' \
  '{"lon":-7.6,"lat":33.56,"gravite":9}' \
  '{"lon":"-7.6); DROP TABLE incidents; --","lat":33.56,"gravite":1}'
do
  curl -s -o /dev/null -w "HTTP %{http_code}\n" -X POST "$API/incidents" \
    -H 'Content-Type: application/json' -d "$BODY"
done

echo "--- verification KNN a la main (PostGIS) ---"
docker exec -i postgis-ambulances psql -U postgres -d ambulances_casablanca <<SQL
WITH pt AS (SELECT geom FROM incidents WHERE id_incident = $ID)
SELECT a.id_ambulance, round(ST_Distance(a.geom, pt.geom)::numeric, 2) AS distance_m
FROM ambulances a, pt
WHERE a.statut = 'libre'
ORDER BY a.geom <-> pt.geom
LIMIT 3;
SQL
