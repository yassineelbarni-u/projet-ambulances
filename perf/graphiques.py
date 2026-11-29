#!/usr/bin/env python3
"""Graphiques optionnels du benchmark (échelle logarithmique). Stdlib + matplotlib."""
import csv
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

BASE = Path(__file__).resolve().parent
TAILLES = ["10k", "100k", "1m"]
QUERIES = ["Q1", "Q2", "Q3", "Q4", "Q5"]

donnees = {(r["taille"], r["requete"]): r for r in csv.DictReader((BASE / "resultats.csv").open())}

# 1) Temps sans / avec index, échelle log.
fig, axes = plt.subplots(1, 5, figsize=(17, 3.6), sharey=True)
for ax, q in zip(axes, QUERIES):
    sans = [float(donnees[(t, q)]["sans_index_ms"]) for t in TAILLES]
    avec = [float(donnees[(t, q)]["avec_index_ms"]) for t in TAILLES]
    x = range(len(TAILLES))
    ax.bar([i - 0.18 for i in x], sans, width=0.36, label="sans index", color="#d95f02")
    ax.bar([i + 0.18 for i in x], avec, width=0.36, label="avec GiST", color="#1b9e77")
    ax.set_yscale("log")
    ax.set_title(q)
    ax.set_xticks(list(x), TAILLES)
    ax.grid(axis="y", alpha=0.3)
axes[0].set_ylabel("temps (ms, échelle log)")
axes[0].legend(fontsize=8)
fig.suptitle("Temps d'exécution sans / avec index GiST (médiane de 3 exécutions)")
fig.tight_layout()
fig.savefig(BASE / "temps_log.png", dpi=130)

# 2) Facteur d'accélération, échelle log.
fig, ax = plt.subplots(figsize=(8, 4.5))
for q in QUERIES:
    facteurs = [float(donnees[(t, q)]["facteur"].rstrip("x")) for t in TAILLES]
    ax.plot(TAILLES, facteurs, marker="o", label=q)
ax.set_yscale("log")
ax.axhline(1, color="grey", linestyle="--", linewidth=1)
ax.set_ylabel("facteur d'accélération (échelle log)")
ax.set_title("Gain apporté par l'index GiST")
ax.grid(alpha=0.3)
ax.legend()
fig.tight_layout()
fig.savefig(BASE / "facteur_acceleration.png", dpi=130)

print("graphiques générés : temps_log.png, facteur_acceleration.png")
