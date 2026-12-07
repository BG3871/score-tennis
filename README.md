# Suis mon match

Le score des matchs de tennis en direct : sur les courts équipés d'un club (QR code par court) et sur la page
personnelle d'un joueur, que ses proches suivent. Un match n'existe qu'une fois : le court et la page du joueur
l'affichent tous les deux, et son score n'est saisi qu'une fois.

## Pages

Côté club (un espace par club, `?club=adresse` ; sans paramètre : le club historique `tec`)
- `index.html` : tableau public du club, par site, avec rencontres en cours, matchs à venir et résultats.
- `saisie.html?k=CLE` : page d'un court, ouverte par son QR code (les anciens QR `?c=N&k=CLE` restent valables).
  Démarrer un match, saisir le score, « c'est moi » pour un joueur inscrit, afficher son match sur ce court.
- `admin.html?k=CLE` : organisateur (clé du club) ou capitaine (clé d'une rencontre) : rencontres, matchs,
  courts, sites, QR codes, partenaires, fréquentation.
- `tv.html` : écran du club-house. `nouveau-club.html` : créer l'espace d'un nouveau club.

Côté joueur
- `joueur.html` : espace du joueur (compte = clé gardée sur le téléphone, lien personnel `joueur.html#cle=…`).
  Créer un match, saisir, confier la saisie (`saisie.html?d=CLE`), prévenir ses proches, historique, réglages.
- `j.html?p=pseudo` : page publique du joueur (page privée : `&v=CLE`), avec alertes du navigateur.

## Données (Supabase, projet `score-tennis`)

Tables `clubs`, `sites`, `terrains`, `equipes`, `rencontres`, `matchs`, `match_joueurs`, `joueurs`, `cles`,
`push_abos`. Lecture publique limitée par RLS ; toutes les écritures passent par des fonctions qui vérifient une clé
(`supabase/2026-12-07-a-suis-mon-match.sql`). La fonction serveur `supabase/functions/notifier` envoie les alertes.

Les anciennes tables `rencontre` / `courts` restent le reflet du club historique (bloc WordPress du club) une fois
`supabase/2026-12-07-b-bascule-ancien-site.sql` appliqué.
