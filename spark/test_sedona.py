"""Test minimal de Sedona : transformaton 4326 -> 32629 d'un point de Casablanca.

Compare avec la valeur de reference calculee dans PostGIS :
  SELECT ST_AsText(ST_Transform(ST_SetSRID(ST_MakePoint(-7.62, 33.57), 4326), 32629));
"""

from sedona.spark import SedonaContext

config = (
    SedonaContext.builder()
    .appName("test-sedona")
    .master("local[1]")
    .config("spark.sql.shuffle.partitions", "1")
    .config("spark.sedona.crs.geotools", "none")  # proj4sedona pour le vecteur
    .getOrCreate()
)
spark = SedonaContext.create(config)

spark.sql(
    """
    SELECT ST_AsText(
             ST_Transform(ST_SetSRID(ST_Point(-7.62, 33.57), 4326),
                          'EPSG:4326', 'EPSG:32629')
           ) AS point,
           ST_AsText(
             ST_Transform(ST_SetSRID(ST_MakePoint(-7.62, 33.57), 4326),
                          'EPSG:4326', 'EPSG:32629')
           ) AS makepoint
    """
).show(truncate=False)

spark.stop()
