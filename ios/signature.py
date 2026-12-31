#!/usr/bin/env python3
"""Signature « distribution » pour TestFlight, sans Mac ni iPhone enregistré.
prepare  : crée chez Apple un certificat de distribution temporaire (clé générée ici) et un profil App Store,
           écrit build/dist.key, build/dist.cer, build/profil.mobileprovision, build/signature.json
nettoyer : supprime ce profil et révoque ce certificat (l'appli déjà envoyée n'est pas touchée)."""
import base64, json, os, subprocess, sys, time, urllib.request, urllib.error

KID, ISS, P8 = os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"], os.path.expanduser(f"~/cles/AuthKey_{os.environ['ASC_KEY_ID']}.p8")
BUNDLE = "ClicandClap"
os.makedirs("build", exist_ok=True)

def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()

def jeton():
    t = int(time.time())
    msg = b64u(json.dumps({"alg": "ES256", "kid": KID, "typ": "JWT"}).encode()) + "." + b64u(json.dumps({"iss": ISS, "iat": t, "exp": t + 900, "aud": "appstoreconnect-v1"}).encode())
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", P8], input=msg.encode(), capture_output=True, check=True).stdout
    # signature DER (SEQUENCE de 2 INTEGER) -> r||s de 32 octets chacun
    i = 2 if der[1] < 0x80 else 3
    def entier(i):
        n = der[i + 1]; v = der[i + 2:i + 2 + n]; return v.lstrip(b"\0").rjust(32, b"\0"), i + 2 + n
    r, i = entier(i); s, _ = entier(i)
    return msg + "." + b64u(r + s)

def api(methode, chemin, corps=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + chemin, method=methode,
                                 data=json.dumps(corps).encode() if corps else None,
                                 headers={"Authorization": "Bearer " + jeton(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            t = r.read(); return json.loads(t) if t else {}
    except urllib.error.HTTPError as e:
        print("Apple a répondu", e.code, e.read().decode()[:1500]); raise

def prepare():
    subprocess.run(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", "build/dist.key", "-out", "build/dist.csr", "-subj", "/CN=Clic&Clap CI/O=Clic&Clap/C=FR"], check=True, capture_output=True)
    csr = open("build/dist.csr").read()
    try:
        c = api("POST", "/v1/certificates", {"data": {"type": "certificates", "attributes": {"certificateType": "DISTRIBUTION", "csrContent": csr}}})
    except urllib.error.HTTPError:
        # trop de certificats : on révoque les anciens certificats temporaires de la fabrique, puis on réessaie
        for x in api("GET", "/v1/certificates?filter[certificateType]=DISTRIBUTION&limit=50")["data"]:
            if "Clic&Clap CI" in (x["attributes"].get("name") or "") + (x["attributes"].get("displayName") or ""):
                api("DELETE", "/v1/certificates/" + x["id"])
        c = api("POST", "/v1/certificates", {"data": {"type": "certificates", "attributes": {"certificateType": "DISTRIBUTION", "csrContent": csr}}})
    cert_id = c["data"]["id"]
    open("build/dist.cer", "wb").write(base64.b64decode(c["data"]["attributes"]["certificateContent"]))
    b = api("GET", f"/v1/bundleIds?filter[identifier]={BUNDLE}")["data"]
    b = [x for x in b if x["attributes"]["identifier"] == BUNDLE][0]
    nom = f"ClicClap AppStore {os.environ.get('GITHUB_RUN_NUMBER', int(time.time()))}"
    p = api("POST", "/v1/profiles", {"data": {"type": "profiles", "attributes": {"name": nom, "profileType": "IOS_APP_STORE"},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": b["id"]}}, "certificates": {"data": [{"type": "certificates", "id": cert_id}]}}}})
    open("build/profil.mobileprovision", "wb").write(base64.b64decode(p["data"]["attributes"]["profileContent"]))
    json.dump({"certificat": cert_id, "profil": p["data"]["id"], "nom": nom, "uuid": p["data"]["attributes"]["uuid"]}, open("build/signature.json", "w"))
    print("Profil :", nom)

def nettoyer():
    try: s = json.load(open("build/signature.json"))
    except Exception: return
    for chemin in ("/v1/profiles/" + s["profil"], "/v1/certificates/" + s["certificat"]):
        try: api("DELETE", chemin)
        except Exception as e: print("nettoyage :", e)

if __name__ == "__main__": {"prepare": prepare, "nettoyer": nettoyer}[sys.argv[1]]()
