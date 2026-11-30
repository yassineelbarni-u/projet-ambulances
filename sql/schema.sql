-- Schema PostGIS du projet Casablanca Ambulance Dispatch.
-- Genere le 2026-11-30 20:00:44 +00 depuis la base ambulances_casablanca.
-- Commande :
--   docker exec postgis-ambulances pg_dump -U postgres -d ambulances_casablanca \
--     --schema-only --no-owner --schema=public
--
-- Ce fichier contient uniquement le schema public (tables, sequences, index GiST,
-- contraintes, fonction affecter_incident et vue v_affectations_geo).
-- L'extension PostGIS doit etre installee AVANT d'appliquer ce fichier :
--   CREATE EXTENSION IF NOT EXISTS postgis;
-- La ligne CREATE SCHEMA public a ete rendue idempotente (IF NOT EXISTS).
-- Ne pas editer a la main : regenerer avec la commande ci-dessus.

--
-- PostgreSQL database dump
--

-- Dumped from database version 17.0 (Debian 17.0-1.pgdg110+1)
-- Dumped by pg_dump version 17.0 (Debian 17.0-1.pgdg110+1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA IF NOT EXISTS public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: affecter_incident(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.affecter_incident(p_id_incident bigint) RETURNS integer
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


--
-- Name: FUNCTION affecter_incident(p_id_incident bigint); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.affecter_incident(p_id_incident bigint) IS 'KNN: 3 ambulances libres les plus proches + hopital le plus proche; idempotent.';


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: affectations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.affectations (
    id_affectation bigint NOT NULL,
    id_incident bigint,
    rang smallint,
    id_ambulance integer,
    distance_m double precision
);


--
-- Name: affectations_id_affectation_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.affectations_id_affectation_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: affectations_id_affectation_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.affectations_id_affectation_seq OWNED BY public.affectations.id_affectation;


--
-- Name: ambulances; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ambulances (
    id_ambulance integer NOT NULL,
    statut text DEFAULT 'libre'::text NOT NULL,
    derniere_maj timestamp with time zone DEFAULT now(),
    geom public.geometry(Point,32629),
    CONSTRAINT ambulances_statut_check CHECK ((statut = ANY (ARRAY['libre'::text, 'occupee'::text])))
);


--
-- Name: communes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.communes (
    id_commune integer NOT NULL,
    nom text NOT NULL,
    geom public.geometry(MultiPolygon,32629)
);


--
-- Name: communes_id_commune_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.communes_id_commune_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: communes_id_commune_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.communes_id_commune_seq OWNED BY public.communes.id_commune;


--
-- Name: hopitaux; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.hopitaux (
    id_hopital integer NOT NULL,
    nom text NOT NULL,
    geom public.geometry(Point,32629)
);


--
-- Name: hopitaux_id_hopital_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.hopitaux_id_hopital_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: hopitaux_id_hopital_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.hopitaux_id_hopital_seq OWNED BY public.hopitaux.id_hopital;


--
-- Name: incidents; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.incidents (
    id_incident bigint NOT NULL,
    date_heure timestamp with time zone DEFAULT now(),
    gravite smallint,
    id_commune integer,
    id_hopital integer,
    dist_hopital_m double precision,
    geom public.geometry(Point,32629)
);


--
-- Name: incidents_id_incident_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.incidents_id_incident_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: incidents_id_incident_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.incidents_id_incident_seq OWNED BY public.incidents.id_incident;


--
-- Name: perf_positions_100k; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.perf_positions_100k (
    id bigint NOT NULL,
    id_ambulance integer,
    ts timestamp with time zone DEFAULT now() NOT NULL,
    statut text NOT NULL,
    geom public.geometry(Point,32629) NOT NULL
);


--
-- Name: perf_positions_100k_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.perf_positions_100k ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.perf_positions_100k_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: perf_positions_10k; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.perf_positions_10k (
    id bigint NOT NULL,
    id_ambulance integer,
    ts timestamp with time zone DEFAULT now() NOT NULL,
    statut text NOT NULL,
    geom public.geometry(Point,32629) NOT NULL
);


--
-- Name: perf_positions_10k_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.perf_positions_10k ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.perf_positions_10k_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: perf_positions_1m; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.perf_positions_1m (
    id bigint NOT NULL,
    id_ambulance integer,
    ts timestamp with time zone DEFAULT now() NOT NULL,
    statut text NOT NULL,
    geom public.geometry(Point,32629) NOT NULL
);


--
-- Name: perf_positions_1m_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.perf_positions_1m ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.perf_positions_1m_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: perf_requetes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.perf_requetes (
    id bigint NOT NULL,
    geom public.geometry(Point,32629) NOT NULL
);


--
-- Name: perf_requetes_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.perf_requetes ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.perf_requetes_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: positions_ambulances; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.positions_ambulances (
    id bigint NOT NULL,
    id_ambulance integer,
    ts timestamp with time zone DEFAULT now(),
    geom public.geometry(Point,32629)
);


--
-- Name: positions_ambulances_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.positions_ambulances_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: positions_ambulances_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.positions_ambulances_id_seq OWNED BY public.positions_ambulances.id;


--
-- Name: v_affectations_geo; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_affectations_geo AS
 SELECT a.id_affectation,
    a.id_incident,
    a.rang,
    a.id_ambulance,
    a.distance_m,
    public.st_x(public.st_transform(i.geom, 4326)) AS incident_lon,
    public.st_y(public.st_transform(i.geom, 4326)) AS incident_lat,
    public.st_x(public.st_transform(amb.geom, 4326)) AS ambulance_lon,
    public.st_y(public.st_transform(amb.geom, 4326)) AS ambulance_lat,
    public.st_makeline(public.st_transform(i.geom, 4326), public.st_transform(amb.geom, 4326)) AS ligne_4326
   FROM ((public.affectations a
     JOIN public.incidents i ON ((i.id_incident = a.id_incident)))
     JOIN public.ambulances amb ON ((amb.id_ambulance = a.id_ambulance)));


--
-- Name: affectations id_affectation; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.affectations ALTER COLUMN id_affectation SET DEFAULT nextval('public.affectations_id_affectation_seq'::regclass);


--
-- Name: communes id_commune; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.communes ALTER COLUMN id_commune SET DEFAULT nextval('public.communes_id_commune_seq'::regclass);


--
-- Name: hopitaux id_hopital; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.hopitaux ALTER COLUMN id_hopital SET DEFAULT nextval('public.hopitaux_id_hopital_seq'::regclass);


--
-- Name: incidents id_incident; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.incidents ALTER COLUMN id_incident SET DEFAULT nextval('public.incidents_id_incident_seq'::regclass);


--
-- Name: positions_ambulances id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.positions_ambulances ALTER COLUMN id SET DEFAULT nextval('public.positions_ambulances_id_seq'::regclass);


--
-- Name: affectations affectations_incident_rang_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.affectations
    ADD CONSTRAINT affectations_incident_rang_key UNIQUE (id_incident, rang);


--
-- Name: affectations affectations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.affectations
    ADD CONSTRAINT affectations_pkey PRIMARY KEY (id_affectation);


--
-- Name: ambulances ambulances_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ambulances
    ADD CONSTRAINT ambulances_pkey PRIMARY KEY (id_ambulance);


--
-- Name: communes communes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.communes
    ADD CONSTRAINT communes_pkey PRIMARY KEY (id_commune);


--
-- Name: hopitaux hopitaux_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.hopitaux
    ADD CONSTRAINT hopitaux_pkey PRIMARY KEY (id_hopital);


--
-- Name: incidents incidents_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.incidents
    ADD CONSTRAINT incidents_pkey PRIMARY KEY (id_incident);


--
-- Name: perf_positions_100k perf_positions_100k_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.perf_positions_100k
    ADD CONSTRAINT perf_positions_100k_pkey PRIMARY KEY (id);


--
-- Name: perf_positions_10k perf_positions_10k_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.perf_positions_10k
    ADD CONSTRAINT perf_positions_10k_pkey PRIMARY KEY (id);


--
-- Name: perf_positions_1m perf_positions_1m_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.perf_positions_1m
    ADD CONSTRAINT perf_positions_1m_pkey PRIMARY KEY (id);


--
-- Name: perf_requetes perf_requetes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.perf_requetes
    ADD CONSTRAINT perf_requetes_pkey PRIMARY KEY (id);


--
-- Name: positions_ambulances positions_ambulances_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.positions_ambulances
    ADD CONSTRAINT positions_ambulances_pkey PRIMARY KEY (id);


--
-- Name: idx_ambulances_geom; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ambulances_geom ON public.ambulances USING gist (geom);


--
-- Name: idx_communes_geom; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_communes_geom ON public.communes USING gist (geom);


--
-- Name: idx_hopitaux_geom; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_hopitaux_geom ON public.hopitaux USING gist (geom);


--
-- Name: idx_incidents_geom; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_incidents_geom ON public.incidents USING gist (geom);


--
-- Name: idx_perf_positions_100k_geom; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_perf_positions_100k_geom ON public.perf_positions_100k USING gist (geom);


--
-- Name: idx_perf_positions_10k_geom; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_perf_positions_10k_geom ON public.perf_positions_10k USING gist (geom);


--
-- Name: idx_perf_positions_1m_geom; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_perf_positions_1m_geom ON public.perf_positions_1m USING gist (geom);


--
-- Name: idx_positions_geom; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_positions_geom ON public.positions_ambulances USING gist (geom);


--
-- Name: affectations affectations_id_ambulance_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.affectations
    ADD CONSTRAINT affectations_id_ambulance_fkey FOREIGN KEY (id_ambulance) REFERENCES public.ambulances(id_ambulance);


--
-- Name: affectations affectations_id_incident_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.affectations
    ADD CONSTRAINT affectations_id_incident_fkey FOREIGN KEY (id_incident) REFERENCES public.incidents(id_incident) ON DELETE CASCADE;


--
-- Name: incidents incidents_id_commune_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.incidents
    ADD CONSTRAINT incidents_id_commune_fkey FOREIGN KEY (id_commune) REFERENCES public.communes(id_commune);


--
-- Name: incidents incidents_id_hopital_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.incidents
    ADD CONSTRAINT incidents_id_hopital_fkey FOREIGN KEY (id_hopital) REFERENCES public.hopitaux(id_hopital);


--
-- Name: positions_ambulances positions_ambulances_id_ambulance_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.positions_ambulances
    ADD CONSTRAINT positions_ambulances_id_ambulance_fkey FOREIGN KEY (id_ambulance) REFERENCES public.ambulances(id_ambulance);


--
-- PostgreSQL database dump complete
--

