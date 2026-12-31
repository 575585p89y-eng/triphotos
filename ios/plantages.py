#!/usr/bin/env python3
"""Récupère les rapports de plantage TestFlight (envoyés depuis l'iPhone) et les chiffre pour le développeur.
Rien de personnel n'est gardé (pas d'adresse e-mail) ; le fichier produit n'est lisible qu'avec la clé privée."""
import json, os, subprocess, sys
sys.path.insert(0, os.path.dirname(__file__))
os.environ.setdefault("GITHUB_RUN_NUMBER", "0")
import signature as S
APP = "6853077053"
out = {"plantages": [], "retours": []}
for typ, cle in (("betaFeedbackCrashSubmissions", "plantages"), ("betaFeedbackScreenshotSubmissions", "retours")):
    try:
        r = S.api("GET", f"/v1/apps/{APP}/{typ}?limit=8&sort=-createdDate")
    except Exception as e:
        out[cle].append({"erreur": str(e)}); continue
    for x in r.get("data", []):
        a = {k: v for k, v in x["attributes"].items() if "mail" not in k.lower() and k not in ("screenshots",)}
        if typ == "betaFeedbackCrashSubmissions":
            try: a["log"] = S.api("GET", f"/v1/betaFeedbackCrashSubmissions/{x['id']}/crashLog")["data"]["attributes"].get("logText", "")[:60000]
            except Exception as e: a["log"] = "indisponible : " + str(e)
        out[cle].append(a)
print("plantages :", len(out["plantages"]), "· retours :", len(out["retours"]))
open("diag.json", "w").write(json.dumps(out))
subprocess.run(["openssl", "rand", "-out", "diag.k", "32"], check=True)
subprocess.run(["openssl", "enc", "-aes-256-cbc", "-pbkdf2", "-in", "diag.json", "-out", "diag.enc", "-pass", "file:diag.k"], check=True)
subprocess.run(["openssl", "pkeyutl", "-encrypt", "-pubin", "-inkey", "diag_pub.pem", "-in", "diag.k", "-out", "diag.k.enc"], check=True)
os.remove("diag.json"); os.remove("diag.k")
