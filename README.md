# Suis mon match

Le score des matchs de tennis en direct : sur les courts équipés d'un club (QR code par court) et sur la page
personnelle d'un joueur, que ses proches suivent. Un match n'existe qu'une fois : le court et la page du joueur
l'affichent tous les deux, et son score n'est saisi qu'une fois.

## Pages

Côté club (un espace par club, `?club=adresse` ; sans paramètre : le club historique `tec`)
- `index.html` : tableau public du club, par site, avec rencontres en cours, matchs à venir et résultats.
- `saisie.html?k=CLE` : page d'un court, ouverte par son QR code (les anciens QR `?c=N&k=CLE` restent valables).
  Démarrer un match, saisir le score, « c'est moi » pour un joueur inscrit, afficher son match sur ce court.
- `admin.html` : espace club, connexion par e-mail (`?club=adresse`) ; organisateur ou capitaine invité :
  rencontres, matchs, courts, sites, QR codes, partenaires, fréquentation, accès (invitations, retrait, coupure
  des anciens liens). Les anciens liens `admin.html?k=CLE` restent acceptés tant qu'ils ne sont pas coupés.
- `tv.html` : écran du club-house. `nouveau-club.html` : créer l'espace d'un nouveau club.

Côté joueur
- `joueur.html` : espace du joueur, connexion par code reçu par e-mail (`compte.js`, Supabase Auth). Les pages
  créées avant les comptes (clé sur le téléphone, lien `joueur.html#cle=…`) sont rattachées à la première connexion.
  Créer un match, saisir, confier la saisie (`saisie.html?d=CLE`), prévenir ses proches, historique, réglages.
- `j.html?p=pseudo` : page publique du joueur (page privée : `&v=CLE`), avec alertes du navigateur.
- `m.html?id=…` : lien d'un seul match (ce que partage un joueur sans Pass).

## Pass joueur et abonnement club

Voir `supabase/2026-12-13-e-pass-joueur.sql`. Un match arrive sur la page du joueur et prévient ses proches si le Pass
n'est pas encore obligatoire (`config_serveur.pass_obligatoire`), si le joueur a un Pass (`joueurs.pass_jusqu`), si le
match se joue sur un court d'un club abonné (`clubs.abonne_jusqu`), ou s'il fait partie de ses 3 matchs d'essai.
Créer un match hors club équipé demande le Pass ou un essai restant. Paiement Stripe (`supabase/2026-12-13-f-stripe.sql`) : la fonction Edge `paiement` ouvre Stripe Checkout (Pass 2,99 €
en paiement unique, club 90 €/an en abonnement) ou le portail client ; `stripe-webhook` vérifie la signature, relit
l'objet chez Stripe et met à jour `joueurs.pass_jusqu`, `clubs.abonne_jusqu` et `abonnements_club`. Secrets Supabase :
`STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`. Prix et portail dans `config_serveur` (`stripe_prix_pass`,
`stripe_prix_club`, `stripe_portail`). Tant que `vente_ouverte`='non', seuls les testeurs (`config_serveur.testeurs` :
pseudos de joueurs et slugs de clubs) voient les boutons de paiement.

## Hébergement

https://suismonmatch.com : Cloudflare Pages (projet `suismonmatch`, branche `main`, aucun build).
La branche `gh-pages` (ancienne adresse bg3871.github.io/score-tennis) ne contient plus que des pages de redirection
vers suismonmatch.com, plus `vendor/` (chargé par le bloc WordPress du club) : ne pas la supprimer.

## Comptes

Connexion sans mot de passe : code à usage unique envoyé par e-mail (Supabase Auth, SMTP Brevo, expéditeur
noreply@suismonmatch.com). Un compte retrouve ses clés (`mes_acces`) : page joueur (`joueurs.user_id`), clubs et
rencontres (`club_membres`, invitations par e-mail). Les fonctions d'écriture vérifient toujours une clé ;
`regenerer_cle` coupe les anciens liens. Voir `supabase/2026-12-08-d-comptes.sql`.

## Données (Supabase, projet `score-tennis`)

Tables `clubs`, `sites`, `terrains`, `equipes`, `rencontres`, `matchs`, `match_joueurs`, `joueurs`, `cles`,
`push_abos`. Lecture publique limitée par RLS ; toutes les écritures passent par des fonctions qui vérifient une clé
(`supabase/2026-12-07-a-suis-mon-match.sql`). La fonction serveur `supabase/functions/notifier` envoie les alertes.

Les anciennes tables `rencontre` / `courts` restent le reflet du club historique (bloc WordPress du club) une fois
`supabase/2026-12-07-b-bascule-ancien-site.sql` appliqué.
