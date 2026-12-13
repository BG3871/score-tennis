-- Suis mon match, étape f : paiements Stripe (Pass joueur 2,99 €, abonnement club 90 €/an).
-- Uniquement des ajouts. Les fonctions stripe_* sont réservées aux fonctions serveur (clé service).
-- Config (config_serveur, privée) : stripe_prix_pass, stripe_prix_club, stripe_portail, vente_ouverte ('oui'/'non'),
-- testeurs (pseudos joueurs et adresses de clubs séparés par des virgules, qui peuvent payer avant l'ouverture).

create table if not exists paiements (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('pass', 'club')),
  joueur_id uuid,                -- pas de clé étrangère : la trace du paiement reste si la page est supprimée
  club_id uuid,
  statut text not null default 'cree' check (statut in ('cree', 'paye', 'expire')),
  session_id text unique,
  montant int,
  created_at timestamptz not null default now(),
  paye_at timestamptz
);
alter table paiements enable row level security;   -- aucune lecture publique

create table if not exists abonnements_club (
  club_id uuid primary key,
  stripe_customer text,
  stripe_subscription text unique,
  statut text not null default '',
  fin timestamptz,
  annule_fin_periode boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table abonnements_club enable row level security;

insert into config_serveur(nom, valeur) values ('vente_ouverte', 'non'), ('testeurs', 'bruno,tec'),
  ('stripe_prix_pass', 'price_…'), ('stripe_prix_club', 'price_…'), ('stripe_portail', 'bpc_…')   -- identifiants Stripe (mode test au 2026-12-13)
on conflict (nom) do nothing;

create or replace function _service() returns boolean
language sql stable as $$
  select coalesce(current_setting('request.jwt.claims', true)::jsonb->>'role', '') = 'service_role';
$$;

create or replace function _cfg(p_nom text) returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select valeur from config_serveur where nom = p_nom), '');
$$;

create or replace function _peut_acheter(p_qui text) returns boolean
language sql stable security definer set search_path = public as $$
  select _cfg('vente_ouverte') = 'oui' or p_qui = any (string_to_array(replace(_cfg('testeurs'), ' ', ''), ','));
$$;

-- État du Pass : + « vente » (le bouton de paiement est-il proposé à ce joueur ?)
create or replace function _pass_infos(p_joueur uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('obligatoire', _pass_obligatoire(), 'actif', coalesce(j.pass_jusqu > now(), false),
    'jusqu', j.pass_jusqu, 'essai_total', 3, 'essai_utilises', (select count(*) from _matchs_essai(j.id)), 'prix', 2.99,
    'vente', _peut_acheter(j.pseudo))
  from joueurs j where j.id = p_joueur;
$$;

-- Espace club (organisateur) : état de l'abonnement
create or replace function club_abonnement(p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c uuid := _club_admin(p_cle); a abonnements_club;
begin
  select * into a from abonnements_club where club_id = c;
  return jsonb_build_object('actif', coalesce((select abonne_jusqu > now() from clubs where id = c), false),
    'jusqu', (select abonne_jusqu from clubs where id = c), 'statut', coalesce(a.statut, ''),
    'annule_fin_periode', coalesce(a.annule_fin_periode, false), 'portail', a.stripe_customer is not null,
    'vente', _peut_acheter((select slug from clubs where id = c)), 'prix', 90);
end $$;
grant execute on function club_abonnement(text) to anon, authenticated;

-- Prépare un paiement (appelée par la fonction serveur « paiement ») : vérifie la clé, enregistre l'opération
create or replace function stripe_preparer(p_type text, p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare j joueurs; c clubs; p paiements; e text;
begin
  if not _service() then raise exception 'interdit'; end if;
  if p_type = 'pass' then
    select * into j from joueurs where id = _ref('joueur', p_cle);
    if j.id is null then raise exception 'cle invalide'; end if;
    if not _peut_acheter(j.pseudo) then raise exception 'vente fermee'; end if;
    -- un paiement en cours de moins de 20 minutes est réutilisé (double clic, retour arrière)
    select * into p from paiements where joueur_id = j.id and type = 'pass' and statut = 'cree' and created_at > now() - interval '20 minutes' order by created_at desc limit 1;
    if p.id is null then insert into paiements(type, joueur_id, montant) values ('pass', j.id, 299) returning * into p; end if;
    select lower(email) into e from auth.users where id = j.user_id;
    return jsonb_build_object('paiement', p.id, 'session', p.session_id, 'prix', _cfg('stripe_prix_pass'), 'email', e, 'pseudo', j.pseudo, 'nom', j.nom);
  elsif p_type = 'club' then
    select * into c from clubs where id = _ref('club', p_cle);
    if c.id is null then raise exception 'cle organisateur invalide'; end if;
    if not _peut_acheter(c.slug) then raise exception 'vente fermee'; end if;
    if exists (select 1 from abonnements_club where club_id = c.id and statut in ('active', 'trialing', 'past_due', 'incomplete')) then raise exception 'club deja abonne'; end if;
    select * into p from paiements where club_id = c.id and type = 'club' and statut = 'cree' and created_at > now() - interval '20 minutes' order by created_at desc limit 1;
    if p.id is null then insert into paiements(type, club_id, montant) values ('club', c.id, 9000) returning * into p; end if;
    return jsonb_build_object('paiement', p.id, 'session', p.session_id, 'prix', _cfg('stripe_prix_club'), 'club', c.id, 'slug', c.slug, 'nom', c.nom,
      'customer', (select stripe_customer from abonnements_club where club_id = c.id));
  end if;
  raise exception 'type inconnu';
end $$;

create or replace function stripe_session(p_paiement uuid, p_session text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not _service() then raise exception 'interdit'; end if;
  update paiements set session_id = p_session where id = p_paiement and (session_id is null or session_id = p_session);
end $$;

-- Pass payé (idempotent : un paiement ne prolonge qu'une fois). Prolonge de 12 mois à partir de la fin actuelle si elle est future.
create or replace function stripe_pass_paye(p_paiement uuid, p_session text, p_montant int) returns boolean
language plpgsql security definer set search_path = public as $$
declare p paiements;
begin
  if not _service() then raise exception 'interdit'; end if;
  select * into p from paiements where id = p_paiement for update;
  if p.id is null or p.type <> 'pass' or p.session_id is distinct from p_session or p.montant <> p_montant then raise exception 'paiement inconnu'; end if;
  if p.statut = 'paye' then return false; end if;
  update paiements set statut = 'paye', paye_at = now() where id = p.id;
  update joueurs set pass_jusqu = greatest(coalesce(pass_jusqu, now()), now()) + interval '12 months' where id = p.joueur_id;
  return true;
end $$;

-- Abonnement club : on recopie l'état de l'abonnement Stripe (toujours relu chez Stripe juste avant)
create or replace function stripe_club_maj(p_club uuid, p_paiement uuid, p_customer text, p_subscription text, p_statut text, p_fin timestamptz, p_annule boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not _service() then raise exception 'interdit'; end if;
  if not exists (select 1 from clubs where id = p_club) then raise exception 'club inconnu'; end if;
  if p_paiement is not null then update paiements set statut = 'paye', paye_at = coalesce(paye_at, now()) where id = p_paiement and club_id = p_club; end if;
  insert into abonnements_club(club_id, stripe_customer, stripe_subscription, statut, fin, annule_fin_periode, updated_at)
    values (p_club, p_customer, p_subscription, p_statut, p_fin, p_annule, now())
  on conflict (club_id) do update set stripe_customer = coalesce(excluded.stripe_customer, abonnements_club.stripe_customer),
    stripe_subscription = excluded.stripe_subscription, statut = excluded.statut, fin = excluded.fin,
    annule_fin_periode = excluded.annule_fin_periode, updated_at = now()
  where abonnements_club.stripe_subscription is null or abonnements_club.stripe_subscription = excluded.stripe_subscription
     or abonnements_club.statut in ('canceled', 'incomplete_expired', '');
  -- accès : payé jusqu'à la fin de la période en cours, tant que l'abonnement n'est pas impayé ou terminé
  update clubs set abonne_jusqu = case when p_statut in ('active', 'trialing', 'past_due') then p_fin
                                       when p_statut = 'canceled' then least(abonne_jusqu, p_fin) else abonne_jusqu end
  where id = p_club;
end $$;

create or replace function stripe_client_club(p_cle text) returns text
language plpgsql security definer set search_path = public as $$
begin
  if not _service() then raise exception 'interdit'; end if;
  return (select stripe_customer from abonnements_club where club_id = _club_admin(p_cle));
end $$;

create or replace function stripe_config() returns jsonb
language sql security definer set search_path = public as $$
  select case when _service() then jsonb_build_object('portail', _cfg('stripe_portail'), 'site', 'https://suismonmatch.com/') end;
$$;
