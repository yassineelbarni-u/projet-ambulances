-- DONNEES DE TEST UNIQUEMENT : 4 « communes » rectangulaires qui couvrent la zone
-- lon [-7.70 ; -7.50], lat [33.50 ; 33.65]. A remplacer par les vraies communes
-- (OSM / fichier enseignant) plus tard : le job Spark n'aura aucun changement.
-- Les rectangles sont definis en WGS84 puis transformes en UTM 29N (32629),
-- comme le reste de la base.

INSERT INTO communes (nom, geom)
SELECT v.nom,
       ST_Multi(
         ST_Transform(
           ST_SetSRID(ST_MakeEnvelope(v.lon1, v.lat1, v.lon2, v.lat2, 4326), 4326),
           32629
         )
       )
FROM (VALUES
    ('TEST_Nord_Ouest', -7.70, 33.575, -7.60, 33.65),
    ('TEST_Nord_Est',   -7.60, 33.575, -7.50, 33.65),
    ('TEST_Sud_Ouest',  -7.70, 33.500, -7.60, 33.575),
    ('TEST_Sud_Est',    -7.60, 33.500, -7.50, 33.575)
) AS v(nom, lon1, lat1, lon2, lat2)
WHERE NOT EXISTS (SELECT 1 FROM communes);

-- Verification : 4 communes de test, toutes en MultiPolygon 32629.
SELECT nom, ST_SRID(geom) AS srid, GeometryType(geom) AS type FROM communes ORDER BY nom;
