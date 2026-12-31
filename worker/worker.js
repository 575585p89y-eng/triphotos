// TriPhotos — serveur (Cloudflare Worker)
// - sert l'appli (index.html, manifest, icônes, service worker)
// - comptes avec clé d'accès (Face ID / empreinte, WebAuthn), familles, sous-comptes, rattachement de comptes
// - partage de photos chiffrées de bout en bout : le serveur ne voit ni les photos, ni leurs noms, ni les titres
//
// Liaisons attendues : DB (D1), PARTAGES (KV), et soit ASSETS (fichiers statiques), soit la variable SOURCE (adresse des fichiers).

const JOUR = 86400000;
const DUREE_SESSION = 180 * JOUR;
const DUREE_PARTAGE = 30 * JOUR;
const MAX_MORCEAU = 9 * 1024 * 1024;            // un morceau chiffré de fichier (le client découpe à 8 Mo)
const MAX_LIENS = 5, MAX_LIEN_FICHIERS = 1500, MAX_LIEN_TAILLE = 300 * 1024 * 1024;
const MAX_FICHIERS = 500, MAX_DEST = 30, MAX_META = 3 * 1024 * 1024;

const TYPES = {html: "text/html; charset=utf-8", js: "text/javascript; charset=utf-8", webmanifest: "application/manifest+json",
  json: "application/json", png: "image/png", svg: "image/svg+xml", txt: "text/plain; charset=utf-8", ico: "image/x-icon"};

export default {
  async fetch(req, env, ctx) {
    const url = new URL(req.url);
    try {
      if (url.pathname === "/.well-known/apple-app-site-association")   // l'appli iPhone Clic&Clap peut utiliser les clés d'accès (Face ID) de ce site
        return new Response(JSON.stringify({webcredentials: {apps: ["AN8377HZB4.ClicandClap"]}}), {headers: {"Content-Type": "application/json", "Cache-Control": "public, max-age=3600"}});
      if (url.pathname.startsWith("/api/")) return await api(req, env, url, ctx);
      return await statique(req, env, url, ctx);
    } catch (e) {
      if (e instanceof Refus) return json({erreur: e.message}, e.statut);
      console.error(e && e.stack || e);
      return json({erreur: "Erreur du serveur. Réessayez dans un instant."}, 500);
    }
  }
};

/* ------------------------------------------------------------------ fichiers de l'appli */
async function statique(req, env, url, ctx) {
  if (req.method !== "GET" && req.method !== "HEAD") return new Response("Méthode non permise", {status: 405});
  let chemin = url.pathname === "/" ? "/index.html" : url.pathname;
  if (!/^\/[A-Za-z0-9._\-\/]+$/.test(chemin) || chemin.includes("..")) return new Response("Introuvable", {status: 404});
  let rep;
  if (env.ASSETS) rep = await env.ASSETS.fetch(new Request(new URL(url.pathname, url.origin), req));
  else {
    const cache = caches.default, cle = new Request(url.origin + chemin);
    rep = await cache.match(cle);
    if (!rep) {
      const src = await fetch(env.SOURCE.replace(/\/$/, "") + chemin, {cf: {cacheTtl: 300}});
      if (!src.ok) return new Response("Introuvable", {status: 404});
      rep = new Response(src.body, {headers: {"Content-Type": TYPES[chemin.split(".").pop()] || "application/octet-stream", "Cache-Control": "public, max-age=300"}});
      ctx.waitUntil(cache.put(cle, rep.clone()));
    }
  }
  const h = new Headers(rep.headers);
  const ext = chemin.split(".").pop();
  if (TYPES[ext]) h.set("Content-Type", TYPES[ext]);
  if (chemin === "/sw.js" || chemin === "/index.html") h.set("Cache-Control", "no-cache");
  h.set("X-Content-Type-Options", "nosniff");
  h.set("Referrer-Policy", "no-referrer");
  h.set("X-Frame-Options", "DENY");
  return new Response(rep.body, {status: rep.status, headers: h});
}

/* ------------------------------------------------------------------ outils */
class Refus extends Error { constructor(msg, statut = 400) { super(msg); this.statut = statut; } }
const json = (o, statut = 200, h = {}) => new Response(JSON.stringify(o), {status: statut, headers: {"Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", "X-TriPhotos": "1", ...h}});
const b64u = buf => { let s = ""; const u = new Uint8Array(buf); for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode(...u.subarray(i, i + 0x8000)); return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, ""); };
const deB64u = s => { s = String(s).replace(/-/g, "+").replace(/_/g, "/"); while (s.length % 4) s += "="; const b = atob(s), u = new Uint8Array(b.length); for (let i = 0; i < b.length; i++) u[i] = b.charCodeAt(i); return u; };
const alea = (n = 16) => b64u(crypto.getRandomValues(new Uint8Array(n)));
const sha256 = async data => new Uint8Array(await crypto.subtle.digest("SHA-256", typeof data === "string" ? new TextEncoder().encode(data) : data));
const maintenant = () => Date.now();
const nomPropre = (s, max = 40) => String(s || "").replace(/[\u0000-\u001f<>]/g, "").trim().slice(0, max);
const egal = (a, b) => { if (a.length !== b.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a[i] ^ b[i]; return d === 0; };
// code d'invitation lisible (sans 0/O/1/I)
const codeLisible = () => { const A = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789", u = crypto.getRandomValues(new Uint8Array(10)); let s = ""; for (const x of u) s += A[x % A.length]; return s.slice(0, 5) + "-" + s.slice(5); };

async function corps(req, max = 64 * 1024) {
  const t = await req.text();
  if (t.length > max) throw new Refus("Requête trop grande.", 413);
  try { return t ? JSON.parse(t) : {}; } catch (e) { throw new Refus("Requête illisible."); }
}

/* ------------------------------------------------------------------ CBOR minimal (pour WebAuthn) */
function cbor(u8) {
  let p = 0;
  const lire = () => {
    const ib = u8[p++], maj = ib >> 5, add = ib & 31;
    let n = add;
    if (add === 24) n = u8[p++];
    else if (add === 25) { n = (u8[p] << 8) | u8[p + 1]; p += 2; }
    else if (add === 26) { n = ((u8[p] << 24) >>> 0) + ((u8[p + 1] << 16) | (u8[p + 2] << 8) | u8[p + 3]); p += 4; }
    else if (add === 27) { let v = 0; for (let i = 0; i < 8; i++) v = v * 256 + u8[p + i]; p += 8; n = v; }
    else if (add > 27) throw new Refus("Clé d'accès illisible.");
    switch (maj) {
      case 0: return n;
      case 1: return -1 - n;
      case 2: { const v = u8.slice(p, p + n); p += n; return v; }
      case 3: { const v = new TextDecoder().decode(u8.subarray(p, p + n)); p += n; return v; }
      case 4: { const a = []; for (let i = 0; i < n; i++) a.push(lire()); return a; }
      case 5: { const m = new Map(); for (let i = 0; i < n; i++) { const k = lire(); m.set(k, lire()); } return m; }
      case 6: return lire();
      case 7: return add === 20 ? false : add === 21 ? true : null;
    }
  };
  const v = lire();
  return {v, fin: p};
}
function lireAuthData(ad) {
  if (ad.length < 37) throw new Refus("Clé d'accès illisible.");
  const r = {rpIdHash: ad.slice(0, 32), flags: ad[32], compteur: ((ad[33] << 24) >>> 0) + ((ad[34] << 16) | (ad[35] << 8) | ad[36])};
  if (r.flags & 0x40) {
    const L = (ad[53] << 8) | ad[54];
    r.credId = ad.slice(55, 55 + L);
    r.cose = cbor(ad.subarray(55 + L)).v;
  }
  return r;
}
function coseVersJwk(m) {
  const kty = m.get(1), alg = m.get(3);
  if (kty === 2 && alg === -7 && m.get(-1) === 1) return {alg: -7, jwk: {kty: "EC", crv: "P-256", x: b64u(m.get(-2)), y: b64u(m.get(-3)), ext: true}};
  if (kty === 3 && alg === -257) return {alg: -257, jwk: {kty: "RSA", n: b64u(m.get(-1)), e: b64u(m.get(-2)), alg: "RS256", ext: true}};
  throw new Refus("Ce type de clé d'accès n'est pas pris en charge.");
}
function derVersBrut(der) {   // signature ECDSA DER → r||s (64 octets)
  let p = 2; if (der[1] & 0x80) p = 2 + (der[1] & 0x7f);
  const lireInt = () => { if (der[p++] !== 2) throw new Refus("Signature illisible."); const L = der[p++]; let v = der.slice(p, p + L); p += L; while (v.length > 32 && v[0] === 0) v = v.slice(1); const o = new Uint8Array(32); o.set(v, 32 - v.length); return o; };
  const r = lireInt(), s = lireInt(), out = new Uint8Array(64); out.set(r); out.set(s, 32); return out;
}
async function verifierClientData(cdj, type, defi, origine) {
  let c; try { c = JSON.parse(new TextDecoder().decode(cdj)); } catch (e) { throw new Refus("Clé d'accès illisible."); }
  if (c.type !== type) throw new Refus("Clé d'accès refusée (type).");
  if (c.challenge !== defi) throw new Refus("Clé d'accès refusée (défi expiré). Réessayez.");
  if (c.origin !== origine) throw new Refus("Clé d'accès refusée (adresse).");
}
async function prendreDefi(env, id) {
  const r = await env.DB.prepare("SELECT valeur, expire FROM defis WHERE id = ?").bind(String(id || "")).first();
  await env.DB.prepare("DELETE FROM defis WHERE id = ? OR expire < ?").bind(String(id || ""), maintenant()).run();
  if (!r || r.expire < maintenant()) throw new Refus("La demande a expiré. Réessayez.");
  return r.valeur;
}
async function nouveauDefi(env) {
  const id = alea(12), valeur = alea(32);
  await env.DB.prepare("INSERT INTO defis (id, valeur, expire) VALUES (?, ?, ?)").bind(id, valeur, maintenant() + 5 * 60000).run();
  return {id, valeur};
}

/* ------------------------------------------------------------------ sessions */
async function ouvrirSession(env, compteId) {
  const jeton = alea(32), hash = b64u(await sha256(jeton));
  await env.DB.prepare("INSERT INTO sessions (hash, compte_id, expire) VALUES (?, ?, ?)").bind(hash, compteId, maintenant() + DUREE_SESSION).run();
  return `tp_session=${jeton}; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=${DUREE_SESSION / 1000}`;
}
async function moi(req, env) {
  const m = /(?:^|;\s*)tp_session=([A-Za-z0-9_\-]+)/.exec(req.headers.get("Cookie") || "");
  if (!m) return null;
  const hash = b64u(await sha256(m[1]));
  const r = await env.DB.prepare("SELECT c.* FROM sessions s JOIN comptes c ON c.id = s.compte_id WHERE s.hash = ? AND s.expire > ?").bind(hash, maintenant()).first();
  return r || null;
}
const exiger = c => { if (!c) throw new Refus("Vous n'êtes pas connecté.", 401); return c; };

// comptes avec qui je peux échanger : ma famille (sauf moi) et mes comptes rattachés
async function relations(env, c) {
  const fam = c.famille_id ? (await env.DB.prepare("SELECT id, nom, role FROM comptes WHERE famille_id = ? AND id != ? ORDER BY cree").bind(c.famille_id, c.id).all()).results : [];
  const con = (await env.DB.prepare("SELECT c.id, c.nom FROM contacts k JOIN comptes c ON c.id = k.b WHERE k.a = ? ORDER BY c.nom").bind(c.id).all()).results;
  const vus = new Set(fam.map(x => x.id));
  return [...fam.map(x => ({...x, lien: "famille"})), ...con.filter(x => !vus.has(x.id)).map(x => ({...x, lien: "contact"}))];
}

/* ------------------------------------------------------------------ API */
async function api(req, env, url, ctx) {
  const M = req.method, P = url.pathname.slice(4).replace(/\/+$/, "");   // ex. "/moi"
  // protection contre les requêtes venues d'autres sites
  if (M !== "GET" && M !== "HEAD") {
    const o = req.headers.get("Origin");
    if (!o || o !== url.origin) throw new Refus("Origine refusée.", 403);
  }
  const origine = url.origin, rpId = url.hostname;
  let r;

  if (P === "/moi" && M === "GET") {
    const c = await moi(req, env);
    if (!c) return json({connecte: false}, 401);
    const famille = c.famille_id ? await env.DB.prepare("SELECT id, nom, proprietaire FROM familles WHERE id = ?").bind(c.famille_id).first() : null;
    const rel = await relations(env, c);
    const appareils = (await env.DB.prepare("SELECT id, nom, vu FROM appareils WHERE compte_id = ? ORDER BY cree").bind(c.id).all()).results;
    const nbCles = (await env.DB.prepare("SELECT COUNT(*) n FROM passkeys WHERE compte_id = ?").bind(c.id).first()).n;
    return json({connecte: true, compte: {id: c.id, nom: c.nom, role: c.role}, famille: famille && {id: famille.id, nom: famille.nom, proprietaire: famille.proprietaire === c.id},
      membres: rel.filter(x => x.lien === "famille"), contacts: rel.filter(x => x.lien === "contact"), appareils, nbCles});
  }

  /* --- création de compte (ou activation d'un sous-compte / nouvel appareil avec un code) */
  if (P === "/inscription/options" && M === "POST") {
    const b = await corps(req);
    let nom = nomPropre(b.nom), userId = alea(16);
    if (b.code) {
      const inv = await invitation(env, b.code);
      if (inv.type === "appareil") { const cible = await env.DB.prepare("SELECT id, nom FROM comptes WHERE id = ?").bind(inv.cible).first(); if (!cible) throw new Refus("Ce compte n'existe plus."); nom = cible.nom; userId = b64u(new TextEncoder().encode(cible.id)); }
    }
    if (!nom) throw new Refus("Indiquez votre prénom.");
    const d = await nouveauDefi(env);
    return json({defi: d.id, options: {challenge: d.valeur, rp: {name: "TriPhotos", id: rpId}, user: {id: userId, name: nom, displayName: nom},
      pubKeyCredParams: [{type: "public-key", alg: -7}, {type: "public-key", alg: -257}], timeout: 120000, attestation: "none",
      authenticatorSelection: {residentKey: "required", requireResidentKey: true, userVerification: "preferred"}}});
  }
  if (P === "/inscription/verifier" && M === "POST") {
    const b = await corps(req);
    const valeur = await prendreDefi(env, b.defi);
    const cdj = deB64u(b.clientDataJSON);
    await verifierClientData(cdj, "webauthn.create", valeur, origine);
    const att = cbor(deB64u(b.attestationObject)).v;
    const ad = lireAuthData(att.get("authData"));
    if (!egal(ad.rpIdHash, await sha256(rpId))) throw new Refus("Clé d'accès refusée (site).");
    if (!(ad.flags & 0x01) || !ad.cose) throw new Refus("Clé d'accès refusée.");
    const {alg, jwk} = coseVersJwk(ad.cose);
    const credId = b64u(ad.credId);
    if (await env.DB.prepare("SELECT 1 FROM passkeys WHERE id = ?").bind(credId).first()) throw new Refus("Cette clé d'accès est déjà enregistrée.");
    let compteId, inv = null;
    if (b.code) inv = await invitation(env, b.code);
    if (inv && inv.type === "appareil") {
      compteId = inv.cible;
      await env.DB.prepare("DELETE FROM invitations WHERE code = ?").bind(inv.code).run();
    } else {
      const nom = nomPropre(b.nom);
      if (!nom) throw new Refus("Indiquez votre prénom.");
      compteId = alea(12);
      await env.DB.prepare("INSERT INTO comptes (id, nom, role, cree) VALUES (?, ?, 'principal', ?)").bind(compteId, nom, maintenant()).run();
    }
    await env.DB.prepare("INSERT INTO passkeys (id, compte_id, jwk, alg, compteur, cree) VALUES (?, ?, ?, ?, ?, ?)").bind(credId, compteId, JSON.stringify(jwk), alg, ad.compteur, maintenant()).run();
    if (inv && inv.type !== "appareil") await appliquerInvitation(env, inv, await env.DB.prepare("SELECT * FROM comptes WHERE id = ?").bind(compteId).first());
    return json({ok: true, compte: compteId}, 200, {"Set-Cookie": await ouvrirSession(env, compteId)});
  }

  /* --- connexion */
  if (P === "/connexion/options" && M === "POST") {
    const d = await nouveauDefi(env);
    return json({defi: d.id, options: {challenge: d.valeur, rpId, timeout: 120000, userVerification: "preferred", allowCredentials: []}});
  }
  if (P === "/connexion/verifier" && M === "POST") {
    const b = await corps(req);
    const valeur = await prendreDefi(env, b.defi);
    const pk = await env.DB.prepare("SELECT * FROM passkeys WHERE id = ?").bind(String(b.id || "")).first();
    if (!pk) throw new Refus("Cette clé d'accès n'est pas reconnue. A-t-elle été créée sur ce site ?", 401);
    const cdj = deB64u(b.clientDataJSON), adBrut = deB64u(b.authenticatorData);
    await verifierClientData(cdj, "webauthn.get", valeur, origine);
    const ad = lireAuthData(adBrut);
    if (!egal(ad.rpIdHash, await sha256(rpId))) throw new Refus("Clé d'accès refusée (site).", 401);
    if (!(ad.flags & 0x01)) throw new Refus("Clé d'accès refusée.", 401);
    const signe = new Uint8Array(adBrut.length + 32); signe.set(adBrut); signe.set(await sha256(cdj), adBrut.length);
    const jwk = JSON.parse(pk.jwk);
    let ok;
    if (pk.alg === -7) {
      const k = await crypto.subtle.importKey("jwk", jwk, {name: "ECDSA", namedCurve: "P-256"}, false, ["verify"]);
      ok = await crypto.subtle.verify({name: "ECDSA", hash: "SHA-256"}, k, derVersBrut(deB64u(b.signature)), signe);
    } else {
      const k = await crypto.subtle.importKey("jwk", jwk, {name: "RSASSA-PKCS1-v1_5", hash: "SHA-256"}, false, ["verify"]);
      ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", k, deB64u(b.signature), signe);
    }
    if (!ok) throw new Refus("Clé d'accès refusée (signature).", 401);
    if (ad.compteur && pk.compteur && ad.compteur <= pk.compteur) throw new Refus("Clé d'accès refusée (compteur).", 401);
    await env.DB.prepare("UPDATE passkeys SET compteur = ? WHERE id = ?").bind(ad.compteur, pk.id).run();
    return json({ok: true, compte: pk.compte_id}, 200, {"Set-Cookie": await ouvrirSession(env, pk.compte_id)});
  }
  if (P === "/deconnexion" && M === "POST") {
    const m = /(?:^|;\s*)tp_session=([A-Za-z0-9_\-]+)/.exec(req.headers.get("Cookie") || "");
    if (m) await env.DB.prepare("DELETE FROM sessions WHERE hash = ?").bind(b64u(await sha256(m[1]))).run();
    return json({ok: true}, 200, {"Set-Cookie": "tp_session=; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=0"});
  }

  /* --- invitations (lecture publique, pour la page d'arrivée) */
  r = /^\/invitation\/([A-Z0-9\-]{6,20})$/.exec(P);
  if (r && M === "GET") {
    const inv = await invitation(env, r[1]);
    const de = await env.DB.prepare("SELECT nom FROM comptes WHERE id = ?").bind(inv.de).first();
    const cible = inv.cible ? await env.DB.prepare("SELECT nom FROM comptes WHERE id = ?").bind(inv.cible).first() : null;
    const fam = inv.type === "famille" ? await env.DB.prepare("SELECT f.nom FROM comptes c JOIN familles f ON f.id = c.famille_id WHERE c.id = ?").bind(inv.de).first() : null;
    return json({type: inv.type, de: de ? de.nom : "", cible: cible ? cible.nom : "", famille: fam ? fam.nom : ""});
  }

  /* --- liens « grands-parents » : lecture publique, sans compte. Le contenu est chiffré, la clé reste dans l'adresse (#…) et n'arrive jamais au serveur */
  r = /^\/liens\/([A-Za-z0-9_\-]{10,40})$/.exec(P);
  if (r && M === "GET") {
    const L = await env.PARTAGES.get(`lien:${r[1]}`, "json");
    if (!L) throw new Refus("Ce lien n'existe plus.", 404);
    return json({meta: (await env.PARTAGES.get(`lm:${r[1]}`)) || "", fichiers: L.fichiers, maj: L.maj});
  }
  r = /^\/liens\/([A-Za-z0-9_\-]{10,40})\/f\/(\d+)\/(\d+)$/.exec(P);
  if (r && M === "GET") {
    const v = await env.PARTAGES.get(`l:${r[1]}:${+r[2]}:${+r[3]}`, "arrayBuffer");
    if (!v) throw new Refus("Photo introuvable.", 404);
    return new Response(v, {headers: {"Content-Type": "application/octet-stream", "Cache-Control": "public, max-age=604800, immutable"}});
  }

  /* --- Aide et assistance : demandes (bug, question, assistance, suggestion), avec ou sans compte */
  if (P.startsWith("/aide")) {
    await tablesAide(env);
    if (P === "/aide/faq" && M === "GET") return json({faq: (await env.PARTAGES.get("aide:faq", "json")) || []});
    if (P === "/aide" && M === "POST") {
      const b = await corps(req, 1400 * 1024);
      const type = ["bug", "question", "assistance", "suggestion"].includes(b.type) ? b.type : "question";
      const message = String(b.message || "").replace(/\u0000/g, "").trim().slice(0, 5000);
      if (message.length < 5) throw new Refus("Décrivez votre demande en quelques mots.");
      const ip = req.headers.get("CF-Connecting-IP") || "?", cleIp = `aide:ip:${b64u(await sha256("clicclap" + ip)).slice(0, 16)}:${Math.floor(maintenant() / 3600000)}`;
      const nIp = +(await env.PARTAGES.get(cleIp) || 0);
      if (nIp >= 10) throw new Refus("Trop de demandes envoyées. Réessayez dans une heure.", 429);
      await env.PARTAGES.put(cleIp, String(nIp + 1), {expirationTtl: 3700});
      const c0 = await moi(req, env);
      const id = alea(12), suivi = alea(18), t = maintenant();
      const numero = "CC-" + new Date(t).toISOString().slice(2, 10).replace(/-/g, "") + "-" + codeLisible().slice(0, 4);
      const urgent = /bloqu|plante|crash|perdu|disparu|efface|supprim|impossible|plus rien|ne marche plus|ne fonctionne plus/i.test(message);
      const priorite = type === "suggestion" ? "basse" : (type === "bug" && urgent) || (type === "assistance" && urgent) ? "haute" : "normale";
      let capture = 0;
      if (typeof b.capture === "string" && /^data:image\/(jpeg|png|webp);base64,/.test(b.capture) && b.capture.length < 1300 * 1024) { await env.PARTAGES.put(`aide:cap:${id}`, b.capture, {expirationTtl: 365 * 86400}); capture = 1; }
      const contexte = JSON.stringify(b.contexte || {}).slice(0, 2000);
      await env.DB.prepare("INSERT INTO demandes (id, numero, suivi, type, priorite, statut, message, contact, contexte, capture, compte_id, cree, maj) VALUES (?, ?, ?, ?, ?, 'recue', ?, ?, ?, ?, ?, ?, ?)")
        .bind(id, numero, b64u(await sha256(suivi)), type, priorite, message, nomPropre(b.contact, 120), contexte, capture, c0 ? c0.id : null, t, t).run();
      return json({ok: true, id, numero, suivi, priorite});
    }
    if (P === "/aide/suivi" && M === "POST") {   // l'utilisateur suit ses demandes grâce au jeton reçu à l'envoi
      const b = await corps(req), out = [];
      for (const d of (b.demandes || []).slice(0, 50)) {
        const r0 = await env.DB.prepare("SELECT id, numero, type, statut, message, cree, maj, suivi FROM demandes WHERE id = ?").bind(String(d.id)).first();
        if (!r0 || r0.suivi !== b64u(await sha256(String(d.suivi || "")))) continue;
        const msgs = (await env.DB.prepare("SELECT de, texte, cree FROM aide_messages WHERE demande_id = ? ORDER BY cree").bind(r0.id).all()).results;
        out.push({id: r0.id, numero: r0.numero, type: r0.type, statut: r0.statut, message: r0.message, cree: r0.cree, maj: r0.maj, messages: msgs});
      }
      return json({demandes: out});
    }
    let ra = /^\/aide\/([A-Za-z0-9_\-]{10,30})\/message$/.exec(P);
    if (ra && M === "POST") {
      const b = await corps(req), d = await env.DB.prepare("SELECT id, suivi FROM demandes WHERE id = ?").bind(ra[1]).first();
      if (!d || d.suivi !== b64u(await sha256(String(b.suivi || "")))) throw new Refus("Demande introuvable.", 404);
      const texte = String(b.texte || "").trim().slice(0, 3000); if (!texte) throw new Refus("Message vide.");
      await env.DB.batch([env.DB.prepare("INSERT INTO aide_messages (demande_id, de, texte, cree) VALUES (?, 'client', ?, ?)").bind(d.id, texte, maintenant()),
        env.DB.prepare("UPDATE demandes SET statut = CASE WHEN statut = 'close' THEN 'recue' ELSE statut END, maj = ?, lu_admin = 0 WHERE id = ?").bind(maintenant(), d.id)]);
      return json({ok: true});
    }
    throw new Refus("Adresse inconnue.", 404);
  }

  // tout le reste demande d'être connecté
  const c = exiger(await moi(req, env));

  /* --- mon compte : export de mes données (réversibilité) et suppression définitive */
  if (P === "/compte/export" && M === "GET") {
    const famille = c.famille_id ? await env.DB.prepare("SELECT nom, proprietaire, cree FROM familles WHERE id = ?").bind(c.famille_id).first() : null;
    const rel = await relations(env, c);
    const appareils = (await env.DB.prepare("SELECT nom, cree, vu FROM appareils WHERE compte_id = ?").bind(c.id).all()).results;
    const partages = (await env.DB.prepare("SELECT id, nb, taille, cree, expire FROM partages WHERE de = ?").bind(c.id).all()).results;
    const recus = (await env.DB.prepare("SELECT p.id, p.nb, p.cree, d.etat FROM destinataires d JOIN partages p ON p.id = d.partage_id WHERE d.compte_id = ?").bind(c.id).all()).results;
    const liens = (await env.PARTAGES.list({prefix: `lu:${c.id}:`})).keys.length;
    const demandes = (await env.DB.prepare("SELECT numero, type, statut, message, cree FROM demandes WHERE compte_id = ?").bind(c.id).all().catch(() => ({results: []}))).results;
    return json({format: "Clic&Clap — export du compte", date: new Date().toISOString(),
      note: "Les photos partagées sont chiffrées de bout en bout : le serveur ne peut pas les lire. Vos photos et albums restent sur vos appareils (voir l'export local).",
      compte: {id: c.id, nom: c.nom, role: c.role, cree: c.cree}, famille: famille && {nom: famille.nom, proprietaire: famille.proprietaire === c.id, cree: famille.cree},
      relations: rel.map(x => ({nom: x.nom, lien: x.lien})), appareils, partages_envoyes: partages, partages_recus: recus, liens_grands_parents: liens, demandes_assistance: demandes});
  }
  if (P === "/compte/supprimer" && M === "POST") {
    const b = await corps(req);
    if (b.confirmation !== "SUPPRIMER") throw new Refus("Confirmation manquante.");
    const ids = [c.id, ...(await env.DB.prepare("SELECT id FROM comptes WHERE cree_par = ? AND role != 'principal'").bind(c.id).all()).results.map(x => x.id)];
    for (const id of ids) await supprimerCompte(env, id);
    return json({ok: true, supprimes: ids.length}, 200, {"Set-Cookie": "tp_session=; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=0"});
  }

  /* --- administration (SB CONSULTING) : suivi central des demandes d'assistance et FAQ */
  if (P.startsWith("/admin")) {
    await tablesAide(env);
    const admins = (await env.PARTAGES.get("admin:comptes", "json")) || [];
    if (P === "/admin/revendiquer" && M === "POST") {   // code à usage unique, créé par l'éditeur dans le stockage du serveur
      const b = await corps(req), code = await env.PARTAGES.get("admin:code");
      if (!code || String(b.code || "").trim().toUpperCase() !== code) throw new Refus("Code incorrect.", 403);
      await env.PARTAGES.delete("admin:code");
      if (!admins.includes(c.id)) admins.push(c.id);
      await env.PARTAGES.put("admin:comptes", JSON.stringify(admins));
      return json({ok: true});
    }
    if (!admins.includes(c.id)) throw new Refus("Réservé à l'administrateur.", 403);
    if (P === "/admin/moi" && M === "GET") {
      const n = await env.DB.prepare("SELECT COUNT(*) n FROM demandes WHERE statut IN ('recue','en_cours') OR lu_admin = 0").first();
      return json({admin: true, ouvertes: n.n});
    }
    if (P === "/admin/demandes" && M === "GET") {
      const st = url.searchParams.get("statut") || "ouvertes";
      const w = st === "toutes" ? "1=1" : st === "ouvertes" ? "statut IN ('recue','en_cours') OR lu_admin = 0" : "statut = ?";
      const q = env.DB.prepare(`SELECT d.id, d.numero, d.type, d.priorite, d.statut, d.message, d.contact, d.contexte, d.capture, d.cree, d.maj, d.lu_admin, c.nom compte FROM demandes d LEFT JOIN comptes c ON c.id = d.compte_id WHERE ${w}
        ORDER BY CASE d.priorite WHEN 'haute' THEN 0 WHEN 'normale' THEN 1 ELSE 2 END, d.cree LIMIT 300`);
      const L = (await (w.includes("?") ? q.bind(st) : q).all()).results;
      return json({demandes: L});
    }
    let rd = /^\/admin\/demandes\/([A-Za-z0-9_\-]{10,30})(\/capture|\/repondre|\/maj)?$/.exec(P);
    if (rd) {
      const d = await env.DB.prepare("SELECT * FROM demandes WHERE id = ?").bind(rd[1]).first();
      if (!d) throw new Refus("Demande introuvable.", 404);
      if (!rd[2] && M === "GET") {
        const msgs = (await env.DB.prepare("SELECT de, texte, cree FROM aide_messages WHERE demande_id = ? ORDER BY cree").bind(d.id).all()).results;
        await env.DB.prepare("UPDATE demandes SET lu_admin = 1 WHERE id = ?").bind(d.id).run();
        delete d.suivi; return json({demande: d, messages: msgs});
      }
      if (rd[2] === "/capture" && M === "GET") return json({capture: await env.PARTAGES.get(`aide:cap:${d.id}`)});
      if (rd[2] === "/repondre" && M === "POST") {
        const b = await corps(req), texte = String(b.texte || "").trim().slice(0, 5000); if (!texte) throw new Refus("Réponse vide.");
        await env.DB.batch([env.DB.prepare("INSERT INTO aide_messages (demande_id, de, texte, cree) VALUES (?, 'equipe', ?, ?)").bind(d.id, texte, maintenant()),
          env.DB.prepare("UPDATE demandes SET statut = ?, maj = ?, lu_admin = 1 WHERE id = ?").bind(b.cloturer ? "close" : "repondue", maintenant(), d.id)]);
        return json({ok: true});
      }
      if (rd[2] === "/maj" && M === "POST") {
        const b = await corps(req);
        const statut = ["recue", "en_cours", "repondue", "close"].includes(b.statut) ? b.statut : d.statut;
        const priorite = ["haute", "normale", "basse"].includes(b.priorite) ? b.priorite : d.priorite;
        const type = ["bug", "question", "assistance", "suggestion"].includes(b.type) ? b.type : d.type;
        await env.DB.prepare("UPDATE demandes SET statut = ?, priorite = ?, type = ?, maj = ? WHERE id = ?").bind(statut, priorite, type, maintenant(), d.id).run();
        return json({ok: true});
      }
    }
    if (P === "/admin/faq" && M === "POST") {   // FAQ enrichie à partir des questions récurrentes, après validation
      const b = await corps(req, 256 * 1024);
      const faq = (b.faq || []).slice(0, 200).map(x => ({q: String(x.q || "").slice(0, 300), r: String(x.r || "").slice(0, 4000)})).filter(x => x.q && x.r);
      await env.PARTAGES.put("aide:faq", JSON.stringify(faq));
      return json({ok: true, n: faq.length});
    }
    throw new Refus("Adresse inconnue.", 404);
  }

  if (P === "/famille" && M === "POST") {
    if (c.famille_id) throw new Refus("Vous faites déjà partie d'une famille.");
    const b = await corps(req), id = alea(12);
    await env.DB.prepare("INSERT INTO familles (id, nom, proprietaire, cree) VALUES (?, ?, ?, ?)").bind(id, nomPropre(b.nom) || `Famille de ${c.nom}`, c.id, maintenant()).run();
    await env.DB.prepare("UPDATE comptes SET famille_id = ? WHERE id = ?").bind(id, c.id).run();
    return json({ok: true, famille: id});
  }
  if (P === "/sous-compte" && M === "POST") {
    const b = await corps(req), nom = nomPropre(b.nom);
    if (!nom) throw new Refus("Indiquez le prénom.");
    let fam = c.famille_id;
    if (!fam) {   // on crée la famille au passage
      fam = alea(12);
      await env.DB.prepare("INSERT INTO familles (id, nom, proprietaire, cree) VALUES (?, ?, ?, ?)").bind(fam, `Famille de ${c.nom}`, c.id, maintenant()).run();
      await env.DB.prepare("UPDATE comptes SET famille_id = ? WHERE id = ?").bind(fam, c.id).run();
    }
    const n = (await env.DB.prepare("SELECT COUNT(*) n FROM comptes WHERE famille_id = ?").bind(fam).first()).n;
    if (n >= 20) throw new Refus("Une famille peut compter 20 comptes au plus.");
    const id = alea(12);
    await env.DB.prepare("INSERT INTO comptes (id, nom, famille_id, role, cree_par, cree) VALUES (?, ?, ?, 'sous-compte', ?, ?)").bind(id, nom, fam, c.id, maintenant()).run();
    const code = await creerInvitation(env, "appareil", c.id, id, 14);
    return json({ok: true, compte: id, code, lien: `${origine}/#invitation=${code}`});
  }
  if (P === "/invitation" && M === "POST") {
    const b = await corps(req), type = b.type;
    if (!["famille", "contact", "appareil"].includes(type)) throw new Refus("Type d'invitation inconnu.");
    let cible = null;
    if (type === "famille" && !c.famille_id) {
      const fam = alea(12);
      await env.DB.prepare("INSERT INTO familles (id, nom, proprietaire, cree) VALUES (?, ?, ?, ?)").bind(fam, `Famille de ${c.nom}`, c.id, maintenant()).run();
      await env.DB.prepare("UPDATE comptes SET famille_id = ? WHERE id = ?").bind(fam, c.id).run();
    }
    if (type === "appareil") {
      cible = c.id;
      if (b.compte && b.compte !== c.id) {   // nouvel appareil pour un sous-compte que j'ai créé
        const s = await env.DB.prepare("SELECT id FROM comptes WHERE id = ? AND cree_par = ? AND famille_id = ?").bind(String(b.compte), c.id, c.famille_id || "").first();
        if (!s) throw new Refus("Vous ne pouvez pas faire cela pour ce compte.", 403);
        cible = s.id;
      }
    }
    const code = await creerInvitation(env, type, c.id, cible, type === "appareil" ? 1 : 14);
    return json({ok: true, code, lien: `${origine}/#invitation=${code}`});
  }
  if (P === "/invitation/accepter" && M === "POST") {
    const b = await corps(req), inv = await invitation(env, b.code);
    if (inv.type === "appareil") throw new Refus("Ce code sert à activer un compte sur un nouvel appareil : déconnectez-vous d'abord.");
    const res = await appliquerInvitation(env, inv, c);
    return json({ok: true, ...res});
  }
  if (P === "/contact/retirer" && M === "POST") {
    const b = await corps(req);
    await env.DB.prepare("DELETE FROM contacts WHERE (a = ? AND b = ?) OR (a = ? AND b = ?)").bind(c.id, String(b.compte), String(b.compte), c.id).run();
    return json({ok: true});
  }
  if (P === "/famille/quitter" && M === "POST") {
    if (!c.famille_id) return json({ok: true});
    await env.DB.prepare("UPDATE comptes SET famille_id = NULL WHERE id = ?").bind(c.id).run();
    return json({ok: true});
  }
  if (P === "/renommer" && M === "POST") {
    const b = await corps(req), nom = nomPropre(b.nom);
    if (!nom) throw new Refus("Indiquez un prénom.");
    let cible = c.id;
    if (b.compte && b.compte !== c.id) {
      const s = await env.DB.prepare("SELECT id FROM comptes WHERE id = ? AND cree_par = ?").bind(String(b.compte), c.id).first();
      if (!s) throw new Refus("Vous ne pouvez pas renommer ce compte.", 403);
      cible = s.id;
    }
    await env.DB.prepare("UPDATE comptes SET nom = ? WHERE id = ?").bind(nom, cible).run();
    return json({ok: true});
  }

  /* --- appareils : chacun a sa clé publique de chiffrement (la clé privée ne quitte jamais l'appareil) */
  if (P === "/appareil" && M === "POST") {
    const b = await corps(req);
    const cle = b.cle;
    if (!cle || cle.kty !== "EC" || cle.crv !== "P-256" || !cle.x || !cle.y) throw new Refus("Clé d'appareil invalide.");
    const propre = JSON.stringify({kty: "EC", crv: "P-256", x: String(cle.x), y: String(cle.y)});
    if (b.id) {
      const a = await env.DB.prepare("SELECT id FROM appareils WHERE id = ? AND compte_id = ?").bind(String(b.id), c.id).first();
      if (a) { await env.DB.prepare("UPDATE appareils SET vu = ?, nom = ? WHERE id = ?").bind(maintenant(), nomPropre(b.nom, 30) || "Appareil", a.id).run(); return json({ok: true, id: a.id}); }
    }
    const n = (await env.DB.prepare("SELECT COUNT(*) n FROM appareils WHERE compte_id = ?").bind(c.id).first()).n;
    if (n >= 20) throw new Refus("Trop d'appareils sur ce compte.");
    const id = alea(12);
    await env.DB.prepare("INSERT INTO appareils (id, compte_id, nom, cle, cree, vu) VALUES (?, ?, ?, ?, ?, ?)").bind(id, c.id, nomPropre(b.nom, 30) || "Appareil", propre, maintenant(), maintenant()).run();
    return json({ok: true, id});
  }
  if (P === "/appareil/retirer" && M === "POST") {
    const b = await corps(req);
    await env.DB.prepare("DELETE FROM appareils WHERE id = ? AND compte_id = ?").bind(String(b.id), c.id).run();
    return json({ok: true});
  }
  if (P === "/destinataires" && M === "GET") {
    const rel = await relations(env, c);
    const ids = [...rel.map(x => x.id), c.id];
    const app = (await env.DB.prepare(`SELECT id, compte_id, cle FROM appareils WHERE compte_id IN (${ids.map(() => "?").join(",")})`).bind(...ids).all()).results;
    const par = id => app.filter(a => a.compte_id === id).map(a => ({id: a.id, cle: JSON.parse(a.cle)}));
    return json({moi: {id: c.id, nom: c.nom, appareils: par(c.id)}, destinataires: rel.map(x => ({...x, appareils: par(x.id)}))});
  }

  /* --- partages */
  if (P === "/partages" && M === "POST") {
    const b = await corps(req, MAX_META + 512 * 1024);
    if (typeof b.meta !== "string" || b.meta.length > MAX_META) throw new Refus("Partage trop volumineux.");
    const dest = [...new Set((b.destinataires || []).map(String))];
    if (!dest.length || dest.length > MAX_DEST) throw new Refus("Choisissez au moins un destinataire.");
    const autorises = new Set((await relations(env, c)).map(x => x.id));
    if (dest.some(d => !autorises.has(d))) throw new Refus("Vous ne pouvez partager qu'avec votre famille et vos comptes rattachés.", 403);
    const fichiers = b.fichiers || [];
    if (!fichiers.length || fichiers.length > MAX_FICHIERS) throw new Refus("Nombre de fichiers invalide.");
    const comptesCles = new Set([...dest, c.id]);
    const app = (await env.DB.prepare(`SELECT id, compte_id FROM appareils WHERE compte_id IN (${[...comptesCles].map(() => "?").join(",")})`).bind(...comptesCles).all()).results;
    const appOk = new Set(app.map(a => a.id));
    const cles = (b.cles || []).filter(k => appOk.has(String(k.appareil_id)));
    const id = alea(12), t = maintenant(), taille = fichiers.reduce((s, f) => s + (+f.taille || 0), 0);
    const st = [env.DB.prepare("INSERT INTO partages (id, de, meta, nb, taille, cree, expire, complet) VALUES (?, ?, '', ?, ?, ?, ?, 0)").bind(id, c.id, fichiers.length, taille, t, t + DUREE_PARTAGE)];
    fichiers.forEach((f, i) => st.push(env.DB.prepare("INSERT INTO fichiers (partage_id, idx, taille, morceaux) VALUES (?, ?, ?, ?)").bind(id, i, Math.max(0, +f.taille || 0), Math.max(1, Math.min(400, +f.morceaux || 1)))));
    for (const d of dest) st.push(env.DB.prepare("INSERT INTO destinataires (partage_id, compte_id, etat) VALUES (?, ?, 'nouveau')").bind(id, d));
    for (const k of cles) st.push(env.DB.prepare("INSERT OR REPLACE INTO cles (partage_id, appareil_id, eph, iv, ct) VALUES (?, ?, ?, ?, ?)").bind(id, String(k.appareil_id), JSON.stringify(k.eph), String(k.iv), String(k.ct)));
    await env.PARTAGES.put(`m:${id}`, b.meta, {expirationTtl: DUREE_PARTAGE / 1000});   // titre et noms des fichiers, chiffrés
    await env.DB.batch(st);
    return json({ok: true, id});
  }
  r = /^\/partages\/([A-Za-z0-9_\-]+)\/f\/(\d+)\/(\d+)$/.exec(P);
  if (r && M === "PUT") {
    const p = await env.DB.prepare("SELECT * FROM partages WHERE id = ? AND de = ?").bind(r[1], c.id).first();
    if (!p || p.complet) throw new Refus("Partage introuvable.", 404);
    const f = await env.DB.prepare("SELECT * FROM fichiers WHERE partage_id = ? AND idx = ?").bind(p.id, +r[2]).first();
    if (!f || +r[3] >= f.morceaux) throw new Refus("Morceau invalide.");
    const lg = +req.headers.get("Content-Length") || 0;
    if (lg > MAX_MORCEAU) throw new Refus("Morceau trop gros.", 413);
    const data = await req.arrayBuffer();
    if (data.byteLength > MAX_MORCEAU || data.byteLength < 28) throw new Refus("Morceau invalide.", 413);
    await env.PARTAGES.put(`p:${p.id}:${+r[2]}:${+r[3]}`, data, {expirationTtl: Math.max(60, Math.round((p.expire - maintenant()) / 1000))});
    return json({ok: true});
  }
  r = /^\/partages\/([A-Za-z0-9_\-]+)\/complet$/.exec(P);
  if (r && M === "POST") {
    await env.DB.prepare("UPDATE partages SET complet = 1 WHERE id = ? AND de = ?").bind(r[1], c.id).run();
    return json({ok: true});
  }
  if (P === "/recus" && M === "GET") {
    const appareil = req.headers.get("X-Appareil") || "";
    const t = maintenant();
    const L = (await env.DB.prepare(`SELECT p.id, p.de, p.meta, p.nb, p.taille, p.cree, p.expire, d.etat, c.nom AS de_nom, k.eph, k.iv, k.ct
      FROM destinataires d JOIN partages p ON p.id = d.partage_id LEFT JOIN comptes c ON c.id = p.de
      LEFT JOIN cles k ON k.partage_id = p.id AND k.appareil_id = ?
      WHERE d.compte_id = ? AND d.etat != 'retire' AND p.complet = 1 AND p.expire > ? ORDER BY p.cree DESC LIMIT 200`).bind(appareil, c.id, t).all()).results;
    const ids = L.map(x => x.id);
    const F = ids.length ? (await env.DB.prepare(`SELECT partage_id, idx, taille, morceaux FROM fichiers WHERE partage_id IN (${ids.map(() => "?").join(",")}) ORDER BY idx`).bind(...ids).all()).results : [];
    if (Math.random() < 0.05) ctx.waitUntil(nettoyer(env));
    const metas = await Promise.all(L.map(x => env.PARTAGES.get(`m:${x.id}`)));
    return json({recus: L.map((x, i) => ({id: x.id, de: {id: x.de, nom: x.de_nom || "?"}, meta: metas[i] || "", nb: x.nb, taille: x.taille, cree: x.cree, expire: x.expire, etat: x.etat,
      cle: x.ct ? {eph: JSON.parse(x.eph), iv: x.iv, ct: x.ct} : null, fichiers: F.filter(f => f.partage_id === x.id).map(f => ({idx: f.idx, taille: f.taille, morceaux: f.morceaux}))}))});
  }
  if (P === "/envoyes" && M === "GET") {
    const appareil = req.headers.get("X-Appareil") || "";
    const L = (await env.DB.prepare(`SELECT p.id, p.meta, p.nb, p.taille, p.cree, p.expire, k.eph, k.iv, k.ct FROM partages p LEFT JOIN cles k ON k.partage_id = p.id AND k.appareil_id = ?
      WHERE p.de = ? AND p.complet = 1 AND p.expire > ? ORDER BY p.cree DESC LIMIT 100`).bind(appareil, c.id, maintenant()).all()).results;
    const ids = L.map(x => x.id);
    const D = ids.length ? (await env.DB.prepare(`SELECT d.partage_id, d.etat, c.nom FROM destinataires d JOIN comptes c ON c.id = d.compte_id WHERE d.partage_id IN (${ids.map(() => "?").join(",")})`).bind(...ids).all()).results : [];
    const metas = await Promise.all(L.map(x => env.PARTAGES.get(`m:${x.id}`)));
    return json({envoyes: L.map((x, i) => ({id: x.id, meta: metas[i] || "", nb: x.nb, taille: x.taille, cree: x.cree, expire: x.expire, cle: x.ct ? {eph: JSON.parse(x.eph), iv: x.iv, ct: x.ct} : null,
      destinataires: D.filter(d => d.partage_id === x.id).map(d => ({nom: d.nom, etat: d.etat}))}))});
  }
  r = /^\/partages\/([A-Za-z0-9_\-]+)\/f\/(\d+)\/(\d+)$/.exec(P);
  if (r && M === "GET") {
    if (!(await peutLire(env, r[1], c.id))) throw new Refus("Partage introuvable.", 404);
    const v = await env.PARTAGES.get(`p:${r[1]}:${+r[2]}:${+r[3]}`, "arrayBuffer");
    if (!v) throw new Refus("Ce fichier n'est plus disponible (les partages sont gardés 30 jours).", 410);
    return new Response(v, {headers: {"Content-Type": "application/octet-stream", "Cache-Control": "private, max-age=86400"}});
  }
  r = /^\/partages\/([A-Za-z0-9_\-]+)\/etat$/.exec(P);
  if (r && M === "POST") {
    const b = await corps(req);
    if (!["vu", "ajoute", "retire"].includes(b.etat)) throw new Refus("État inconnu.");
    await env.DB.prepare("UPDATE destinataires SET etat = ? WHERE partage_id = ? AND compte_id = ? AND (etat != 'ajoute' OR ? = 'retire')").bind(b.etat, r[1], c.id, b.etat).run();
    return json({ok: true});
  }
  r = /^\/partages\/([A-Za-z0-9_\-]+)$/.exec(P);
  if (r && M === "DELETE") {   // l'expéditeur annule son partage
    const p = await env.DB.prepare("SELECT id FROM partages WHERE id = ? AND de = ?").bind(r[1], c.id).first();
    if (!p) throw new Refus("Partage introuvable.", 404);
    await supprimerPartage(env, p.id);
    return json({ok: true});
  }

  /* --- « reclés » : un appareil qui a la clé d'un partage la transmet, chiffrée, aux appareils ajoutés depuis */
  if (P === "/a-recler" && M === "GET") {
    const appareil = req.headers.get("X-Appareil") || "";
    const L = (await env.DB.prepare(`SELECT p.id FROM partages p JOIN cles k ON k.partage_id = p.id AND k.appareil_id = ?
      WHERE p.expire > ? AND p.complet = 1 AND (p.de = ? OR EXISTS (SELECT 1 FROM destinataires d WHERE d.partage_id = p.id AND d.compte_id = ?)) LIMIT 100`).bind(appareil, maintenant(), c.id, c.id).all()).results;
    const out = [];
    for (const {id} of L) {
      const manquants = (await env.DB.prepare(`SELECT a.id, a.cle FROM appareils a WHERE (a.compte_id IN (SELECT compte_id FROM destinataires WHERE partage_id = ?) OR a.compte_id = (SELECT de FROM partages WHERE id = ?))
        AND NOT EXISTS (SELECT 1 FROM cles k WHERE k.partage_id = ? AND k.appareil_id = a.id) LIMIT 40`).bind(id, id, id).all()).results;
      if (manquants.length) {
        const k = await env.DB.prepare("SELECT eph, iv, ct FROM cles WHERE partage_id = ? AND appareil_id = ?").bind(id, appareil).first();
        out.push({partage_id: id, cle: {eph: JSON.parse(k.eph), iv: k.iv, ct: k.ct}, appareils: manquants.map(a => ({id: a.id, cle: JSON.parse(a.cle)}))});
      }
    }
    return json({a_recler: out});
  }
  if (P === "/recles" && M === "POST") {
    const b = await corps(req, 512 * 1024);
    const st = [];
    for (const k of (b.cles || []).slice(0, 400)) {
      const pid = String(k.partage_id), aid = String(k.appareil_id);
      if (!(await peutLire(env, pid, c.id))) continue;
      const ok = await env.DB.prepare(`SELECT 1 FROM appareils a WHERE a.id = ? AND (a.compte_id IN (SELECT compte_id FROM destinataires WHERE partage_id = ?) OR a.compte_id = (SELECT de FROM partages WHERE id = ?))`).bind(aid, pid, pid).first();
      if (ok) st.push(env.DB.prepare("INSERT OR IGNORE INTO cles (partage_id, appareil_id, eph, iv, ct) VALUES (?, ?, ?, ?, ?)").bind(pid, aid, JSON.stringify(k.eph), String(k.iv), String(k.ct)));
    }
    if (st.length) await env.DB.batch(st);
    return json({ok: true, n: st.length});
  }

  /* --- liens « grands-parents » (gestion par leur créateur) */
  if (P === "/liens" && M === "POST") {
    const mes = await env.PARTAGES.list({prefix: `lu:${c.id}:`});
    if (mes.keys.length >= MAX_LIENS) throw new Refus(`Vous avez déjà ${MAX_LIENS} liens. Supprimez-en un d'abord.`);
    const id = alea(15), t = maintenant();
    await env.PARTAGES.put(`lien:${id}`, JSON.stringify({de: c.id, cree: t, maj: t, taille: 0, fichiers: []}));
    await env.PARTAGES.put(`lu:${c.id}:${id}`, "1");
    return json({ok: true, id});
  }
  if (P === "/mes-liens" && M === "GET") {
    const mes = await env.PARTAGES.list({prefix: `lu:${c.id}:`});
    const L = await Promise.all(mes.keys.map(async k => { const id = k.name.split(":")[2], x = await env.PARTAGES.get(`lien:${id}`, "json"); return x && {id, nb: x.fichiers.length, taille: x.taille, cree: x.cree, maj: x.maj}; }));
    return json({liens: L.filter(Boolean)});
  }
  r = /^\/liens\/([A-Za-z0-9_\-]{10,40})(\/.*)?$/.exec(P);
  if (r) {
    const id = r[1], suite = r[2] || "", L = await env.PARTAGES.get(`lien:${id}`, "json");
    if (!L || L.de !== c.id) throw new Refus("Lien introuvable.", 404);
    if (suite === "/fichiers" && M === "POST") {
      const b = await corps(req, 256 * 1024), F = (b.fichiers || []).slice(0, 300).map(f => ({taille: Math.max(0, +f.taille || 0), morceaux: Math.max(1, Math.min(4, +f.morceaux || 1))}));
      const taille = L.taille + F.reduce((s, f) => s + f.taille, 0);
      if (!F.length || L.fichiers.length + F.length > MAX_LIEN_FICHIERS || taille > MAX_LIEN_TAILLE) throw new Refus("Ce lien est plein (300 Mo). Créez-en un autre ou supprimez des photos.");
      const debut = L.fichiers.length; L.fichiers.push(...F); L.taille = taille;
      await env.PARTAGES.put(`lien:${id}`, JSON.stringify(L));
      return json({ok: true, debut});
    }
    let m = /^\/f\/(\d+)\/(\d+)$/.exec(suite);
    if (m && M === "PUT") {
      const f = L.fichiers[+m[1]]; if (!f || +m[2] >= f.morceaux) throw new Refus("Morceau invalide.");
      const data = await req.arrayBuffer();
      if (data.byteLength > MAX_MORCEAU || data.byteLength < 28) throw new Refus("Morceau invalide.", 413);
      await env.PARTAGES.put(`l:${id}:${+m[1]}:${+m[2]}`, data);
      return json({ok: true});
    }
    if (suite === "/meta" && M === "POST") {
      const b = await corps(req, MAX_META + 1024);
      if (typeof b.meta !== "string" || b.meta.length > MAX_META) throw new Refus("Trop volumineux.");
      await env.PARTAGES.put(`lm:${id}`, b.meta); L.maj = maintenant(); await env.PARTAGES.put(`lien:${id}`, JSON.stringify(L));
      return json({ok: true});
    }
    if (suite === "" && M === "DELETE") {
      for (let i = 0; i < L.fichiers.length; i++) for (let k = 0; k < L.fichiers[i].morceaux; k++) await env.PARTAGES.delete(`l:${id}:${i}:${k}`);
      await env.PARTAGES.delete(`lm:${id}`); await env.PARTAGES.delete(`lien:${id}`); await env.PARTAGES.delete(`lu:${c.id}:${id}`);
      return json({ok: true});
    }
  }

  throw new Refus("Adresse inconnue.", 404);
}

let AIDE_PRETE = false;
async function tablesAide(env) {
  if (AIDE_PRETE) return;
  await env.DB.batch([
    env.DB.prepare("CREATE TABLE IF NOT EXISTS demandes (id TEXT PRIMARY KEY, numero TEXT NOT NULL, suivi TEXT NOT NULL, type TEXT NOT NULL, priorite TEXT NOT NULL, statut TEXT NOT NULL, message TEXT NOT NULL, contact TEXT, contexte TEXT, capture INTEGER NOT NULL DEFAULT 0, compte_id TEXT, cree INTEGER NOT NULL, maj INTEGER NOT NULL, lu_admin INTEGER NOT NULL DEFAULT 0)"),
    env.DB.prepare("CREATE INDEX IF NOT EXISTS demandes_statut ON demandes(statut)"),
    env.DB.prepare("CREATE TABLE IF NOT EXISTS aide_messages (demande_id TEXT NOT NULL, de TEXT NOT NULL, texte TEXT NOT NULL, cree INTEGER NOT NULL)"),
    env.DB.prepare("CREATE INDEX IF NOT EXISTS aide_messages_d ON aide_messages(demande_id)")]);
  AIDE_PRETE = true;
}
async function supprimerCompte(env, id) {
  const mes = (await env.DB.prepare("SELECT id FROM partages WHERE de = ?").bind(id).all()).results;
  for (const p of mes) await supprimerPartage(env, p.id);
  const liens = (await env.PARTAGES.list({prefix: `lu:${id}:`})).keys;
  for (const k of liens) {
    const lid = k.name.split(":")[2], L = await env.PARTAGES.get(`lien:${lid}`, "json");
    if (L) for (let i = 0; i < L.fichiers.length; i++) for (let m = 0; m < L.fichiers[i].morceaux; m++) await env.PARTAGES.delete(`l:${lid}:${i}:${m}`);
    await env.PARTAGES.delete(`lm:${lid}`); await env.PARTAGES.delete(`lien:${lid}`); await env.PARTAGES.delete(k.name);
  }
  const c = await env.DB.prepare("SELECT famille_id FROM comptes WHERE id = ?").bind(id).first();
  if (c && c.famille_id) {
    const f = await env.DB.prepare("SELECT proprietaire FROM familles WHERE id = ?").bind(c.famille_id).first();
    if (f && f.proprietaire === id) {
      const autre = await env.DB.prepare("SELECT id FROM comptes WHERE famille_id = ? AND id != ? AND role = 'principal' ORDER BY cree LIMIT 1").bind(c.famille_id, id).first()
        || await env.DB.prepare("SELECT id FROM comptes WHERE famille_id = ? AND id != ? ORDER BY cree LIMIT 1").bind(c.famille_id, id).first();
      if (autre) await env.DB.prepare("UPDATE familles SET proprietaire = ? WHERE id = ?").bind(autre.id, c.famille_id).run();
      else await env.DB.prepare("DELETE FROM familles WHERE id = ?").bind(c.famille_id).run();
    }
  }
  await env.DB.batch([
    env.DB.prepare("DELETE FROM cles WHERE appareil_id IN (SELECT id FROM appareils WHERE compte_id = ?)").bind(id),
    env.DB.prepare("DELETE FROM passkeys WHERE compte_id = ?").bind(id),
    env.DB.prepare("DELETE FROM sessions WHERE compte_id = ?").bind(id),
    env.DB.prepare("DELETE FROM appareils WHERE compte_id = ?").bind(id),
    env.DB.prepare("DELETE FROM contacts WHERE a = ? OR b = ?").bind(id, id),
    env.DB.prepare("DELETE FROM destinataires WHERE compte_id = ?").bind(id),
    env.DB.prepare("DELETE FROM invitations WHERE de = ? OR cible = ?").bind(id, id),
    env.DB.prepare("UPDATE comptes SET cree_par = NULL WHERE cree_par = ?").bind(id),
    env.DB.prepare("DELETE FROM comptes WHERE id = ?").bind(id)]);
  try { await env.DB.prepare("UPDATE demandes SET compte_id = NULL WHERE compte_id = ?").bind(id).run(); } catch (e) {}
}
async function peutLire(env, pid, compteId) {
  return !!(await env.DB.prepare("SELECT 1 FROM partages p WHERE p.id = ? AND p.expire > ? AND (p.de = ? OR EXISTS (SELECT 1 FROM destinataires d WHERE d.partage_id = p.id AND d.compte_id = ? AND d.etat != 'retire'))").bind(pid, maintenant(), compteId, compteId).first());
}
async function invitation(env, code) {
  const inv = await env.DB.prepare("SELECT * FROM invitations WHERE code = ?").bind(String(code || "").toUpperCase().trim()).first();
  if (!inv || inv.expire < maintenant()) throw new Refus("Ce code d'invitation n'est pas valable (ou a expiré).", 404);
  return inv;
}
async function creerInvitation(env, type, de, cible, jours) {
  const code = codeLisible();
  await env.DB.prepare("INSERT INTO invitations (code, type, de, cible, expire) VALUES (?, ?, ?, ?, ?)").bind(code, type, de, cible, maintenant() + jours * JOUR).run();
  return code;
}
async function appliquerInvitation(env, inv, c) {
  if (inv.de === c.id) throw new Refus("C'est votre propre invitation : envoyez-la à la personne concernée.");
  if (inv.type === "contact") {
    const t = maintenant();
    await env.DB.batch([env.DB.prepare("INSERT OR IGNORE INTO contacts (a, b, cree) VALUES (?, ?, ?)").bind(c.id, inv.de, t), env.DB.prepare("INSERT OR IGNORE INTO contacts (a, b, cree) VALUES (?, ?, ?)").bind(inv.de, c.id, t)]);
    const de = await env.DB.prepare("SELECT nom FROM comptes WHERE id = ?").bind(inv.de).first();
    return {type: "contact", avec: de ? de.nom : ""};
  }
  if (inv.type === "famille") {
    const de = await env.DB.prepare("SELECT famille_id, nom FROM comptes WHERE id = ?").bind(inv.de).first();
    if (!de || !de.famille_id) throw new Refus("Cette famille n'existe plus.");
    if (c.famille_id && c.famille_id !== de.famille_id) throw new Refus("Vous faites déjà partie d'une autre famille. Quittez-la d'abord (dans Mon compte).");
    await env.DB.prepare("UPDATE comptes SET famille_id = ? WHERE id = ?").bind(de.famille_id, c.id).run();
    return {type: "famille", avec: de.nom};
  }
  throw new Refus("Invitation inconnue.");
}
async function supprimerPartage(env, id) {
  const F = (await env.DB.prepare("SELECT idx, morceaux FROM fichiers WHERE partage_id = ?").bind(id).all()).results;
  for (const f of F) for (let m = 0; m < f.morceaux; m++) await env.PARTAGES.delete(`p:${id}:${f.idx}:${m}`);
  await env.PARTAGES.delete(`m:${id}`);
  await env.DB.batch(["partages:id", "fichiers:partage_id", "destinataires:partage_id", "cles:partage_id"].map(x => { const [t, col] = x.split(":"); return env.DB.prepare(`DELETE FROM ${t} WHERE ${col} = ?`).bind(id); }));
}
async function nettoyer(env) {
  const t = maintenant();
  const vieux = (await env.DB.prepare("SELECT id FROM partages WHERE expire < ? OR (complet = 0 AND cree < ?) LIMIT 20").bind(t, t - JOUR).all()).results;
  for (const {id} of vieux) await supprimerPartage(env, id);
  await env.DB.batch([env.DB.prepare("DELETE FROM sessions WHERE expire < ?").bind(t), env.DB.prepare("DELETE FROM invitations WHERE expire < ?").bind(t), env.DB.prepare("DELETE FROM defis WHERE expire < ?").bind(t)]);
}
