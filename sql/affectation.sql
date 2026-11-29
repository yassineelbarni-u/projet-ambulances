-- KNN automatique : 3 ambulances libres les plus proches + hopital le plus proche.
-- Tout est dans PostGIS pour etre reutilisable par Spark maintenant et l'API plus tard.

-- 1) Idempotence : un seul rang par incident. Bloc conditionnel => script relancable.
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'affectations_incident_rang_key'
          AND conrelid = 'public.affectations'::regclass
    ) THEN
        ALTER TABLE public.affectations
            ADD CONSTRAINT affectations_incident_rang_key UNIQUE (id_incident, rang);
    END IF;
END $$;


-- 2) Fonction de calcul. Le tri KNN utilise toujours geom <-> point (index GiST) ;
--    ST_Distance sert uniquement a afficher la distance en metres.
CREATE OR REPLACE FUNCTION affecter_incident(p_id_incident BIGINT)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_geom           geometry(Point, 32629);
    v_id_hopital     integer;
    v_dist_hopital   double precision;
    n_affectes       integer := 0;
BEGIN
    SELECT geom INTO v_geom FROM incidents WHERE id_incident = p_id_incident;
    IF NOT FOUND OR v_geom IS NULL THEN
        RETURN 0;                       -- incident inexistant : ne rien faire
    END IF;

    -- Remplacement des affectations precedentes de CET incident uniquement.
    DELETE FROM affectations WHERE id_incident = p_id_incident;

    WITH plus_proches AS (
        SELECT a.id_ambulance,
               ST_Distance(a.geom, v_geom) AS distance_m
        FROM ambulances a
        WHERE a.statut = 'libre'
        ORDER BY a.geom <-> v_geom        -- KNN avec l'index GiST
        LIMIT 3
    ), ins AS (
        INSERT INTO affectations (id_incident, rang, id_ambulance, distance_m)
        SELECT p_id_incident,
               row_number() OVER (ORDER BY distance_m, id_ambulance)::smallint,
               id_ambulance,
               distance_m
        FROM plus_proches
        RETURNING 1
    )
    SELECT count(*) INTO n_affectes FROM ins;

    -- Hopital le plus proche ; s'il n'y a aucun hopital, les variables restent NULL.
    SELECT h.id_hopital, ST_Distance(h.geom, v_geom)
    INTO v_id_hopital, v_dist_hopital
    FROM hopitaux h
    ORDER BY h.geom <-> v_geom
    LIMIT 1;

    UPDATE incidents
       SET id_hopital = v_id_hopital,
           dist_hopital_m = v_dist_hopital
     WHERE id_incident = p_id_incident;

    RETURN n_affectes;                   -- nombre d'ambulances affectees
END;
$$;

COMMENT ON FUNCTION affecter_incident(BIGINT) IS
    'KNN: 3 ambulances libres les plus proches + hopital le plus proche; idempotent.';


-- 3) Rattrapage des incidents deja presents sans affectation. Relancable sans effet
--    de bord : apres un premier passage, la condition NOT EXISTS est fausse.
DO $$
DECLARE
    r RECORD;
    nb integer;
    nb_incidents integer := 0;
    nb_affectations integer := 0;
BEGIN
    FOR r IN
        SELECT i.id_incident
        FROM incidents i
        WHERE NOT EXISTS (
            SELECT 1 FROM affectations a WHERE a.id_incident = i.id_incident
        )
        ORDER BY i.id_incident
    LOOP
        nb := affecter_incident(r.id_incident);
        nb_incidents := nb_incidents + 1;
        nb_affectations := nb_affectations + nb;
    END LOOP;
    RAISE NOTICE 'rattrapage : % incidents traites, % affectations creees',
                 nb_incidents, nb_affectations;
END $$;


-- 4) Vue pour l'API / Leaflet : coordonnees en degres (EPSG:4326) des deux points,
--    plus une ligne prete a etre tracee. Aucune table modifiee.
CREATE OR REPLACE VIEW v_affectations_geo AS
SELECT a.id_affectation,
       a.id_incident,
       a.rang,
       a.id_ambulance,
       a.distance_m,
       ST_X(ST_Transform(i.geom, 4326))     AS incident_lon,
       ST_Y(ST_Transform(i.geom, 4326))     AS incident_lat,
       ST_X(ST_Transform(amb.geom, 4326))   AS ambulance_lon,
       ST_Y(ST_Transform(amb.geom, 4326))   AS ambulance_lat,
       ST_MakeLine(ST_Transform(i.geom, 4326),
                   ST_Transform(amb.geom, 4326)) AS ligne_4326
FROM affectations a
JOIN incidents i   ON i.id_incident = a.id_incident
JOIN ambulances amb ON amb.id_ambulance = a.id_ambulance;
