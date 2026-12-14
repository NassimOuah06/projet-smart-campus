#!/usr/bin/env python3
"""Recette de bout en bout : vérifie le contenu d'InfluxDB après un rejeu.

Contrôles :
  - toutes les mesures du fichier rejoué sont présentes ;
  - elles portent l'horodatage d'origine (premier et dernier instant identiques au fichier) ;
  - les quatre types d'alertes du cas B ont été enregistrés.

Usage (variables lues dans l'environnement, voir .env) :
  python3 tests/verifier_influx.py --fichier donnees.csv [--url http://127.0.0.1:8086]
"""
import argparse
import csv
import io
import json
import os
import sys
import urllib.parse
import urllib.request

TYPES_ATTENDUS = {"LUMINAIRE_MUET", "VALEUR_ABERRANTE", "ALLUME_HORS_PLAGE", "PANNE_PRESUMEE"}


def requete(url, org, token, flux):
    corps = json.dumps({"query": flux, "type": "flux",
                        "dialect": {"header": True, "annotations": []}}).encode()
    req = urllib.request.Request(
        f"{url}/api/v2/query?org={urllib.parse.quote(org)}", data=corps, method="POST",
        headers={"Authorization": f"Token {token}", "Content-Type": "application/json",
                 "Accept": "application/csv"})
    with urllib.request.urlopen(req, timeout=30) as rep:
        texte = rep.read().decode()
    return [l for l in csv.DictReader(io.StringIO(texte)) if l.get("result")]


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--fichier", default="donnees.csv")
    p.add_argument("--url", default="http://127.0.0.1:8086")
    a = p.parse_args()
    org, bucket, token = os.environ["INFLUX_ORG"], os.environ["INFLUX_BUCKET"], os.environ["INFLUX_TOKEN"]

    with open(a.fichier, newline="", encoding="utf-8") as f:
        lignes = list(csv.DictReader(f))
    instants = sorted(l["horodatage"] for l in lignes)

    base = f'from(bucket: "{bucket}") |> range(start: 0)'
    mes = base + ' |> filter(fn: (r) => r._measurement == "mesures_eclairage" and r._field == "puissance_w") |> group()'
    n = int(requete(a.url, org, token, mes + " |> count()")[0]["_value"])
    premier = requete(a.url, org, token, mes + ' |> sort(columns: ["_time"]) |> first()')[0]["_time"]
    dernier = requete(a.url, org, token, mes + ' |> sort(columns: ["_time"]) |> last()')[0]["_time"]
    alertes = requete(a.url, org, token, base +
                      ' |> filter(fn: (r) => r._measurement == "alertes" and r._field == "valeur")'
                      ' |> group(columns: ["type"]) |> count()')
    par_type = {l["type"]: int(l["_value"]) for l in alertes}

    print(f"Mesures en base : {n} / {len(lignes)} rejouées")
    print(f"Premier instant : {premier} (fichier : {instants[0]})")
    print(f"Dernier instant : {dernier} (fichier : {instants[-1]})")
    print(f"Alertes par type : {par_type}")

    erreurs = []
    if n != len(lignes):
        erreurs.append("nombre de mesures différent du fichier rejoué")
    if premier.replace(".000", "") != instants[0] or dernier.replace(".000", "") != instants[-1]:
        erreurs.append("horodatage d'origine non conservé")
    manquants = TYPES_ATTENDUS - set(par_type)
    if manquants:
        erreurs.append(f"alertes manquantes : {sorted(manquants)}")
    if any(v != 1 for v in par_type.values()):
        erreurs.append("plusieurs alertes pour une même situation")
    for e in erreurs:
        print("ÉCHEC :", e)
    if erreurs:
        sys.exit(1)
    print("RECETTE OK")


if __name__ == "__main__":
    main()
