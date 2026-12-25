# TriPhotos

Application qui trie les photos par voyage, période et année et propose des albums.
Elle s'installe sur l'iPhone comme une appli (Safari → Partager → « Sur l'écran d'accueil »).

- `public/` : l'application (un seul fichier `index.html`, icônes, manifeste, service worker)
- `worker/` : le serveur Cloudflare (comptes avec clé d'accès Face ID, familles, comptes rattachés, partage chiffré de bout en bout)

Les photos restent sur l'appareil. Seules les photos partagées passent par le serveur, et elles sont chiffrées avant l'envoi :
le serveur ne peut lire ni les photos, ni leurs noms, ni les titres.
