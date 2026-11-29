#!/usr/bin/env python3
"""Verifications HORS LIGNE du simulateur : aucun Kafka, aucune base de donnees.

Usage : simulateur/venv/bin/python simulateur/tester_zone.py
"""

import simulateur as s

CLES_POSITION = {"id_ambulance", "statut", "lon", "lat", "ts"}
CLES_INCIDENT = {"gravite", "lon", "lat", "ts"}


def verifier_incidents(n=1000):
    for i in range(n):
        msg = s.message_incident()
        assert set(msg) == CLES_INCIDENT, f"champs modifies : {msg}"
        assert s.dans_zone(msg["lon"], msg["lat"]), f"incident {i} hors zone : {msg}"
    return n


def verifier_ambulances(ticks=1000):
    ambulances = s.initialiser_ambulances()
    for id_a, etat in ambulances.items():
        assert s.dans_zone(etat["lon"], etat["lat"]), f"position initiale {id_a} hors zone"
        assert set(s.message_position(id_a, etat)) == CLES_POSITION

    deplacements = 0
    for tick in range(ticks):
        for etat in ambulances.values():
            s.deplacer_ambulance(etat)
            deplacements += 1
            assert s.dans_zone(etat["lon"], etat["lat"]), (
                f"tick {tick} hors zone : {etat}"
            )
    return deplacements


if __name__ == "__main__":
    print(f"Zone chargee : {len(s.ARRONDISSEMENTS)} arrondissements")
    print(f"Bornes WGS84 : {tuple(round(v, 4) for v in s.ZONE_BOUNDS)}")
    print(f"Incidents verifies : {verifier_incidents(1000)} / 1000 dans la zone")
    print(f"Deplacements verifies : {verifier_ambulances(1000)} / 1000 ticks")
    print("OK : tous les points sont dans au moins un arrondissement")
