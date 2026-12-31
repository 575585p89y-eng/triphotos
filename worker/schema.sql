-- TriPhotos : comptes, familles, rattachements et partages chiffrés.
-- Les photos ne sont jamais stockées en clair : seuls les fichiers partagés passent par le serveur, chiffrés dans le navigateur.
CREATE TABLE IF NOT EXISTS familles (id TEXT PRIMARY KEY, nom TEXT NOT NULL, proprietaire TEXT NOT NULL, cree INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS comptes (id TEXT PRIMARY KEY, nom TEXT NOT NULL, famille_id TEXT, role TEXT NOT NULL DEFAULT 'principal', cree_par TEXT, cree INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS passkeys (id TEXT PRIMARY KEY, compte_id TEXT NOT NULL, jwk TEXT NOT NULL, alg INTEGER NOT NULL, compteur INTEGER NOT NULL DEFAULT 0, cree INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS passkeys_compte ON passkeys(compte_id);
CREATE TABLE IF NOT EXISTS sessions (hash TEXT PRIMARY KEY, compte_id TEXT NOT NULL, expire INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS defis (id TEXT PRIMARY KEY, valeur TEXT NOT NULL, expire INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS invitations (code TEXT PRIMARY KEY, type TEXT NOT NULL, de TEXT NOT NULL, cible TEXT, expire INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS contacts (a TEXT NOT NULL, b TEXT NOT NULL, cree INTEGER NOT NULL, PRIMARY KEY (a, b));
CREATE TABLE IF NOT EXISTS appareils (id TEXT PRIMARY KEY, compte_id TEXT NOT NULL, nom TEXT NOT NULL, cle TEXT NOT NULL, cree INTEGER NOT NULL, vu INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS appareils_compte ON appareils(compte_id);
CREATE TABLE IF NOT EXISTS partages (id TEXT PRIMARY KEY, de TEXT NOT NULL, meta TEXT NOT NULL, nb INTEGER NOT NULL, taille INTEGER NOT NULL, cree INTEGER NOT NULL, expire INTEGER NOT NULL, complet INTEGER NOT NULL DEFAULT 0);
CREATE INDEX IF NOT EXISTS partages_de ON partages(de);
CREATE TABLE IF NOT EXISTS fichiers (partage_id TEXT NOT NULL, idx INTEGER NOT NULL, taille INTEGER NOT NULL, morceaux INTEGER NOT NULL, PRIMARY KEY (partage_id, idx));
CREATE TABLE IF NOT EXISTS destinataires (partage_id TEXT NOT NULL, compte_id TEXT NOT NULL, etat TEXT NOT NULL DEFAULT 'nouveau', PRIMARY KEY (partage_id, compte_id));
CREATE INDEX IF NOT EXISTS destinataires_compte ON destinataires(compte_id);
CREATE TABLE IF NOT EXISTS cles (partage_id TEXT NOT NULL, appareil_id TEXT NOT NULL, eph TEXT NOT NULL, iv TEXT NOT NULL, ct TEXT NOT NULL, PRIMARY KEY (partage_id, appareil_id));
-- Aide et assistance (créées aussi automatiquement par le serveur au premier usage)
CREATE TABLE IF NOT EXISTS demandes (id TEXT PRIMARY KEY, numero TEXT NOT NULL, suivi TEXT NOT NULL, type TEXT NOT NULL, priorite TEXT NOT NULL, statut TEXT NOT NULL, message TEXT NOT NULL, contact TEXT, contexte TEXT, capture INTEGER NOT NULL DEFAULT 0, compte_id TEXT, cree INTEGER NOT NULL, maj INTEGER NOT NULL, lu_admin INTEGER NOT NULL DEFAULT 0);
CREATE INDEX IF NOT EXISTS demandes_statut ON demandes(statut);
CREATE TABLE IF NOT EXISTS aide_messages (demande_id TEXT NOT NULL, de TEXT NOT NULL, texte TEXT NOT NULL, cree INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS aide_messages_d ON aide_messages(demande_id);
