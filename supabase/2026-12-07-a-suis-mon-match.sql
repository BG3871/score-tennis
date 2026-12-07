-- Suis mon match, étape 2 et 3 : modèle multi-clubs + appli joueur.
-- Partie A : uniquement des AJOUTS (nouvelles tables et fonctions). Les tables historiques
-- rencontre / courts / secrets ne sont pas modifiées : l'ancien site continue de fonctionner.
-- Le match est le seul objet qui porte un score ; le terrain (court) et la page joueur l'affichent.

create table if not exists clubs (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{2,40}$'),
  nom text not null check (length(nom) between 2 and 80),
  sponsors jsonb not null default '[]'::jsonb,
  historique boolean not null default false,   -- true = club de l'ancien site (tables rencontre/courts tenues à jour)
  created_at timestamptz not null default now()
);

create table if not exists sites (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references clubs on delete cascade,
  nom text not null,
  ordre int not null default 0
);

create table if not exists terrains (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references clubs on delete cascade,
  site_id uuid references sites on delete set null,
  num int not null check (num between 1 and 60),
  nom text not null default '',
  unique (club_id, num)
);

create table if not exists equipes (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references clubs on delete cascade,
  nom text not null,
  saison text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists rencontres (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references clubs on delete cascade,
  titre text not null default 'Rencontre',
  type text not null default 'equipes' check (type in ('equipes', 'tournoi', 'libre')),
  camp0 text not null default '',        -- équipe du club (ou vide)
  camp1 text not null default '',        -- équipe visiteuse (ou vide)
  jour date not null default ((now() at time zone 'Europe/Paris')::date),
  statut text not null default 'preparation' check (statut in ('preparation', 'en_cours', 'terminee')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists joueurs (
  id uuid primary key default gen_random_uuid(),
  pseudo text not null unique check (pseudo ~ '^[a-z0-9-]{3,30}$'),
  nom text not null check (length(nom) between 1 and 60),
  publique boolean not null default true,         -- false : page visible seulement avec le lien privé
  autorise_clubs boolean not null default true,   -- un capitaine/organisateur peut ajouter mes matchs à ma page
  created_at timestamptz not null default now()
);

create table if not exists matchs (
  id uuid primary key default gen_random_uuid(),
  club_id uuid references clubs on delete cascade,             -- null = match hors club
  rencontre_id uuid references rencontres on delete cascade,
  terrain_id uuid references terrains on delete set null,
  ordre int not null default 0,
  libelle text not null default '',                            -- Simple 1, Double, Finale…
  camp0 text not null default '',                              -- noms affichés
  camp1 text not null default '',
  format text not null default '2sets_stb' check (format in ('2sets_stb', '3sets', '1set')),
  sets jsonb not null default '[[0,0],[0,0],[0,0]]'::jsonb,
  service smallint check (service in (0, 1)),
  statut text not null default 'attente' check (statut in ('attente', 'en_cours', 'interrompu', 'termine')),
  contexte text not null default '',                           -- tournoi, championnat, amical…
  lieu text not null default '',
  heure_prevue timestamptz,
  cree_par uuid references joueurs on delete set null,
  masque boolean not null default false,                       -- masqué du tableau du club par l'organisateur
  dernier_evt text not null default '',                        -- dernier événement notifié aux proches
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  termine_at timestamptz
);
-- Un terrain n'affiche qu'un match non terminé à la fois
create unique index if not exists matchs_un_par_terrain on matchs (terrain_id) where terrain_id is not null and statut <> 'termine';
create index if not exists matchs_club on matchs (club_id, updated_at desc);
create index if not exists matchs_rencontre on matchs (rencontre_id);

-- Identification d'un joueur dans un match (le match apparaît sur sa page si confirme)
create table if not exists match_joueurs (
  match_id uuid not null references matchs on delete cascade,
  joueur_id uuid not null references joueurs on delete cascade,
  camp smallint not null check (camp in (0, 1)),
  confirme boolean not null default true,
  primary key (match_id, joueur_id)
);
create index if not exists match_joueurs_joueur on match_joueurs (joueur_id);

-- Toutes les clés secrètes, jamais lisibles publiquement. Les outils internes (_cle, _ref…) sont en
-- « security invoker » : appelés directement par un visiteur, ils ne voient pas cette table.
-- club : organisateur · rencontre : capitaine · terrain : QR du court · joueur : compte joueur
-- vue : lien privé d'une page joueur · match : saisie déléguée
create table if not exists cles (
  type text not null check (type in ('club', 'rencontre', 'terrain', 'joueur', 'vue', 'match')),
  ref uuid not null,
  cle text not null unique default encode(extensions.gen_random_bytes(9), 'hex'),
  primary key (type, ref)
);

-- Abonnements des proches aux notifications du navigateur
create table if not exists push_abos (
  id uuid primary key default gen_random_uuid(),
  joueur_id uuid not null references joueurs on delete cascade,
  endpoint text not null,
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now(),
  unique (joueur_id, endpoint)
);

create table if not exists visites_club (
  jour date not null,
  club_id uuid not null references clubs on delete cascade,
  page text not null,
  n integer not null default 0,
  primary key (jour, club_id, page)
);

-- Lecture publique (aucune écriture directe : tout passe par les fonctions ci-dessous)
alter table clubs enable row level security;
alter table sites enable row level security;
alter table terrains enable row level security;
alter table equipes enable row level security;
alter table rencontres enable row level security;
alter table joueurs enable row level security;
alter table matchs enable row level security;
alter table match_joueurs enable row level security;
alter table cles enable row level security;
alter table push_abos enable row level security;
alter table visites_club enable row level security;

drop policy if exists "lecture publique" on clubs;
create policy "lecture publique" on clubs for select using (true);
drop policy if exists "lecture publique" on sites;
create policy "lecture publique" on sites for select using (true);
drop policy if exists "lecture publique" on terrains;
create policy "lecture publique" on terrains for select using (true);
drop policy if exists "lecture publique" on equipes;
create policy "lecture publique" on equipes for select using (true);
drop policy if exists "lecture publique" on rencontres;
create policy "lecture publique" on rencontres for select using (true);
drop policy if exists "joueurs publics" on joueurs;
create policy "joueurs publics" on joueurs for select using (publique);
-- Matchs : ceux du club (non masqués) et ceux des joueurs à page publique. Les autres via page_joueur().
drop policy if exists "matchs visibles" on matchs;
create policy "matchs visibles" on matchs for select using (
  (club_id is not null and not masque)
  or exists (select 1 from joueurs j where j.id = matchs.cree_par and j.publique));
drop policy if exists "liens visibles" on match_joueurs;
create policy "liens visibles" on match_joueurs for select using (
  confirme and exists (select 1 from joueurs j where j.id = match_joueurs.joueur_id and j.publique));

-- Temps réel
do $$ begin
  begin alter publication supabase_realtime add table matchs; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table rencontres; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table clubs; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table match_joueurs; exception when duplicate_object then null; end;
end $$;

-- ───────────────────────── outils internes ─────────────────────────

create or replace function _cle(p_type text, p_ref uuid) returns text
language plpgsql security invoker set search_path = public as $$
declare c text;
begin
  select cle into c from cles where type = p_type and ref = p_ref;
  if c is null then
    insert into cles(type, ref) values (p_type, p_ref) returning cle into c;
  end if;
  return c;
end $$;

create or replace function _ref(p_type text, p_cle text) returns uuid
language sql stable security invoker set search_path = public as $$
  select ref from cles where type = p_type and cle = coalesce(p_cle, '') and coalesce(p_cle, '') <> '';
$$;

-- Club géré par la clé (clé organisateur du club) ; erreur sinon
create or replace function _club_admin(p_cle text) returns uuid
language plpgsql stable security invoker set search_path = public as $$
declare c uuid := _ref('club', p_cle);
begin
  if c is null then raise exception 'cle organisateur invalide'; end if;
  return c;
end $$;

-- Droit de gérer une rencontre : clé organisateur du club ou clé capitaine de la rencontre
create or replace function _droit_rencontre(p_cle text, p_rencontre uuid) returns boolean
language sql stable security invoker set search_path = public as $$
  select exists (select 1 from rencontres r where r.id = p_rencontre and
    (r.club_id = _ref('club', p_cle) or r.id = _ref('rencontre', p_cle)));
$$;

-- Droit de saisir le score d'un match : organisateur, capitaine, QR du terrain où il est placé,
-- joueur identifié ou créateur, ou personne à qui la saisie a été déléguée
create or replace function _peut_saisir(p_match uuid, p_cle text) returns boolean
language sql stable security invoker set search_path = public as $$
  select exists (select 1 from matchs m where m.id = p_match and (
       (m.club_id is not null and m.club_id = _ref('club', p_cle))
    or (m.rencontre_id is not null and m.rencontre_id = _ref('rencontre', p_cle))
    or (m.terrain_id is not null and m.terrain_id = _ref('terrain', p_cle))
    or m.id = _ref('match', p_cle)
    or m.cree_par = _ref('joueur', p_cle)
    or exists (select 1 from match_joueurs mj where mj.match_id = m.id and mj.joueur_id = _ref('joueur', p_cle))));
$$;

create or replace function _sets_ok(p jsonb) returns boolean
language sql immutable as $$
  select jsonb_typeof(p) = 'array' and jsonb_array_length(p) between 1 and 5
    and not exists (select 1 from jsonb_array_elements(p) s
      where jsonb_typeof(s) <> 'array' or jsonb_array_length(s) <> 2
         or (s->>0)::int not between 0 and 40 or (s->>1)::int not between 0 and 40);
$$;

create or replace function _nettoie(p text, n int) returns text
language sql immutable as $$ select left(btrim(coalesce(p, '')), n); $$;

-- ───────────────────────── clubs ─────────────────────────

-- Crée un club ; renvoie le slug et la clé organisateur (à garder précieusement)
create or replace function creer_club(p_nom text, p_slug text, p_nb_terrains int default 4)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c uuid; i int;
begin
  if p_nb_terrains not between 1 and 60 then raise exception 'nombre de courts invalide'; end if;
  if (select count(*) from clubs where created_at > now() - interval '1 hour') > 20 then
    raise exception 'trop de clubs créés, réessayez plus tard';
  end if;
  insert into clubs(nom, slug) values (_nettoie(p_nom, 80), lower(btrim(p_slug))) returning id into c;
  for i in 1..p_nb_terrains loop insert into terrains(club_id, num) values (c, i); end loop;
  return jsonb_build_object('slug', lower(btrim(p_slug)), 'cle', _cle('club', c));
exception when unique_violation then raise exception 'adresse de club deja prise';
end $$;

-- Ce que voit l'organisateur (ou le capitaine) : club, rencontre éventuelle, clés des QR codes
create or replace function admin_ouvrir(p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c uuid := _ref('club', p_cle); r uuid := _ref('rencontre', p_cle);
begin
  if c is null and r is null then raise exception 'cle invalide'; end if;
  if c is null then select club_id into c from rencontres where id = r; end if;
  return jsonb_build_object(
    'role', case when r is null then 'organisateur' else 'capitaine' end,
    'club', (select to_jsonb(x) - 'historique' from clubs x where x.id = c),
    'rencontre', r,
    'qr', case when r is null then (select jsonb_object_agg(t.num, _cle('terrain', t.id)) from terrains t where t.club_id = c) end,
    'cles_rencontres', case when r is null then (select jsonb_object_agg(x.id, _cle('rencontre', x.id)) from rencontres x where x.club_id = c and x.statut <> 'terminee') end);
end $$;

create or replace function admin_club(p_cle text, p_nom text, p_sponsors jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare c uuid := _club_admin(p_cle);
begin
  if jsonb_typeof(p_sponsors) <> 'array' or jsonb_array_length(p_sponsors) > 20 then raise exception 'liste de partenaires invalide'; end if;
  update clubs set nom = _nettoie(p_nom, 80), sponsors = (
    select coalesce(jsonb_agg(jsonb_build_object(
      'nom', _nettoie(s->>'nom', 60),
      'logo', case when coalesce(s->>'logo', '') ~* '^https://' then left(s->>'logo', 500) else '' end,
      'texte', _nettoie(s->>'texte', 120))), '[]'::jsonb)
    from jsonb_array_elements(p_sponsors) s where coalesce(s->>'nom', '') <> '' or coalesce(s->>'logo', '') <> '')
  where id = c;
end $$;

-- Sites et courts : p_sites = [{id?, nom}], p_terrains = [{num, nom, site}] (site = index dans p_sites ou null)
create or replace function admin_installations(p_cle text, p_sites jsonb, p_terrains jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c uuid := _club_admin(p_cle); s jsonb; t jsonb; ids uuid[] := '{}'; sid uuid; i int := 0; nums int[] := '{}';
begin
  if jsonb_typeof(p_sites) <> 'array' or jsonb_array_length(p_sites) > 10 then raise exception 'sites invalides'; end if;
  if jsonb_typeof(p_terrains) <> 'array' or jsonb_array_length(p_terrains) not between 1 and 60 then raise exception 'courts invalides'; end if;
  for s in select * from jsonb_array_elements(p_sites) loop
    sid := nullif(s->>'id', '')::uuid;
    if sid is not null and exists (select 1 from sites where id = sid and club_id = c) then
      update sites set nom = _nettoie(s->>'nom', 40), ordre = i where id = sid;
    else
      insert into sites(club_id, nom, ordre) values (c, _nettoie(s->>'nom', 40), i) returning id into sid;
    end if;
    ids := ids || sid; i := i + 1;
  end loop;
  delete from sites where club_id = c and not (id = any(ids));
  for t in select * from jsonb_array_elements(p_terrains) loop
    nums := nums || (t->>'num')::int;
    insert into terrains(club_id, num, nom, site_id) values (c, (t->>'num')::int, _nettoie(t->>'nom', 40),
      case when t->>'site' ~ '^\d+$' then ids[(t->>'site')::int + 1] end)
    on conflict (club_id, num) do update set nom = excluded.nom, site_id = excluded.site_id;
  end loop;
  -- un court retiré ne doit pas porter de match en cours
  if exists (select 1 from matchs m join terrains x on x.id = m.terrain_id
             where x.club_id = c and not (x.num = any(nums)) and m.statut <> 'termine') then
    raise exception 'un court retire porte encore un match non termine';
  end if;
  delete from terrains where club_id = c and not (num = any(nums));
  return (select jsonb_object_agg(x.num, _cle('terrain', x.id)) from terrains x where x.club_id = c);
end $$;

-- ───────────────────────── rencontres et matchs (organisateur / capitaine) ─────────────────────────

create or replace function admin_rencontre(p_cle text, p_id uuid, p_titre text, p_type text, p_camp0 text, p_camp1 text, p_jour date, p_statut text)
returns uuid language plpgsql security definer set search_path = public as $$
declare c uuid; r uuid := p_id;
begin
  if r is null then
    c := _club_admin(p_cle);
    insert into rencontres(club_id, titre, type, camp0, camp1, jour)
      values (c, _nettoie(p_titre, 80), coalesce(p_type, 'equipes'), _nettoie(p_camp0, 40), _nettoie(p_camp1, 40), coalesce(p_jour, current_date))
      returning id into r;
    perform _cle('rencontre', r);
    return r;
  end if;
  if not _droit_rencontre(p_cle, r) then raise exception 'cle invalide'; end if;
  update rencontres set titre = _nettoie(p_titre, 80), type = coalesce(p_type, type), camp0 = _nettoie(p_camp0, 40),
    camp1 = _nettoie(p_camp1, 40), jour = coalesce(p_jour, jour), statut = coalesce(p_statut, statut), updated_at = now() where id = r;
  if p_statut = 'terminee' then
    -- clôture : les matchs commencés sont figés, ceux jamais joués sont retirés
    delete from matchs where rencontre_id = r and statut = 'attente' and sets = '[[0,0],[0,0],[0,0]]'::jsonb;
    update matchs set statut = 'termine', termine_at = coalesce(termine_at, now()), updated_at = now()
      where rencontre_id = r and statut <> 'termine';
  end if;
  return r;
end $$;

create or replace function admin_rencontre_supprimer(p_cle text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from rencontres where id = p_id and club_id = _club_admin(p_cle);
end $$;

-- Crée ou modifie un match d'une rencontre. p_joueurs = [{pseudo, camp}] : identification par le capitaine (ajout seulement).
create or replace function admin_match(p_cle text, p_rencontre uuid, p_id uuid, p_libelle text, p_camp0 text, p_camp1 text,
  p_terrain int, p_format text, p_ordre int, p_joueurs jsonb default '[]'::jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare r rencontres; m uuid := p_id; t uuid; j jsonb; jid uuid; auto boolean;
begin
  select * into r from rencontres where id = p_rencontre;
  if r.id is null or not _droit_rencontre(p_cle, p_rencontre) then raise exception 'cle invalide'; end if;
  if p_terrain is not null then
    select id into t from terrains where club_id = r.club_id and num = p_terrain;
    if t is null then raise exception 'court inconnu'; end if;
  end if;
  if m is null then
    insert into matchs(club_id, rencontre_id, terrain_id, libelle, camp0, camp1, format, ordre)
      values (r.club_id, r.id, t, _nettoie(p_libelle, 40), _nettoie(p_camp0, 60), _nettoie(p_camp1, 60), coalesce(p_format, '2sets_stb'), coalesce(p_ordre, 0))
      returning id into m;
  else
    update matchs set terrain_id = t, libelle = _nettoie(p_libelle, 40), camp0 = _nettoie(p_camp0, 60), camp1 = _nettoie(p_camp1, 60),
      format = coalesce(p_format, format), ordre = coalesce(p_ordre, ordre), updated_at = now()
      where id = m and rencontre_id = r.id;
    if not found then raise exception 'match inconnu'; end if;
  end if;
  -- identification des joueurs inscrits ; sans autorisation préalable, une demande à valider
  for j in select * from jsonb_array_elements(coalesce(p_joueurs, '[]')) loop
    select id, autorise_clubs into jid, auto from joueurs where pseudo = lower(btrim(j->>'pseudo'));
    if jid is not null then
      insert into match_joueurs(match_id, joueur_id, camp, confirme) values (m, jid, (j->>'camp')::smallint, auto)
      on conflict (match_id, joueur_id) do update set camp = excluded.camp;
    end if;
  end loop;
  return m;
exception when unique_violation then raise exception 'ce court a deja un match non termine';
end $$;

create or replace function admin_match_supprimer(p_cle text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r uuid;
begin
  select rencontre_id into r from matchs where id = p_id;
  if r is null or not _droit_rencontre(p_cle, r) then raise exception 'cle invalide'; end if;
  delete from matchs where id = p_id;
end $$;

-- Masquer / réafficher un match sur le tableau du club (organisateur seulement)
create or replace function admin_masquer(p_cle text, p_id uuid, p_masque boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  update matchs set masque = p_masque, updated_at = now() where id = p_id and club_id = _club_admin(p_cle);
end $$;

-- Libérer un court : le match qui l'occupe en est retiré (il garde son score)
create or replace function liberer_terrain(p_cle text, p_terrain uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t terrains; m matchs;
begin
  select * into t from terrains where id = p_terrain;
  select * into m from matchs where terrain_id = p_terrain and statut <> 'termine';
  if t.id is null or not coalesce(
       t.club_id = _ref('club', p_cle) or t.id = _ref('terrain', p_cle)
    or (m.id is not null and (m.rencontre_id = _ref('rencontre', p_cle) or (_ref('joueur', p_cle) is not null and _peut_saisir(m.id, p_cle)))), false) then
    raise exception 'cle invalide';
  end if;
  update matchs set terrain_id = null, updated_at = now(),
    club_id = case when rencontre_id is null and cree_par is not null then null else club_id end
  where id = m.id;
end $$;

-- ───────────────────────── terrain (QR code du court) ─────────────────────────

-- Ouvre un court par sa clé : club, terrain, match en cours (ou dernier match terminé)
create or replace function terrain_ouvrir(p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t terrains; m matchs;
begin
  select * into t from terrains where id = _ref('terrain', p_cle);
  if t.id is null then raise exception 'cle invalide'; end if;
  select * into m from matchs where terrain_id = t.id and statut <> 'termine';
  return jsonb_build_object('terrain', to_jsonb(t), 'club', (select jsonb_build_object('id', id, 'slug', slug, 'nom', nom) from clubs where id = t.club_id),
    'site', (select nom from sites where id = t.site_id), 'match', case when m.id is null then null else to_jsonb(m) end,
    'rencontre', (select to_jsonb(r) from rencontres r where r.id = m.rencontre_id),
    'joueurs', (select coalesce(jsonb_agg(jsonb_build_object('pseudo', j.pseudo, 'nom', j.nom, 'camp', mj.camp)), '[]') from match_joueurs mj join joueurs j on j.id = mj.joueur_id where mj.match_id = m.id and mj.confirme));
end $$;

-- Démarre un match libre sur un court libre (personne qui a scanné le QR)
create or replace function terrain_demarrer(p_cle text, p_camp0 text, p_camp1 text, p_libelle text, p_format text)
returns uuid language plpgsql security definer set search_path = public as $$
declare t terrains; m uuid; r uuid;
begin
  select * into t from terrains where id = _ref('terrain', p_cle);
  if t.id is null then raise exception 'cle invalide'; end if;
  -- rattaché à la rencontre en cours du club s'il n'y en a qu'une
  select id into r from rencontres where club_id = t.club_id and statut = 'en_cours' and (select count(*) from rencontres x where x.club_id = t.club_id and x.statut = 'en_cours') = 1;
  insert into matchs(club_id, rencontre_id, terrain_id, libelle, camp0, camp1, format)
    values (t.club_id, r, t.id, _nettoie(p_libelle, 40), _nettoie(p_camp0, 60), _nettoie(p_camp1, 60), coalesce(p_format, '2sets_stb'))
    returning id into m;
  return m;
exception when unique_violation then raise exception 'ce court a deja un match non termine';
end $$;

-- Place un match de joueur sur un court : il faut la clé du court (présence sur place) et un droit sur le match
create or replace function placer_match(p_match uuid, p_cle text, p_cle_terrain text) returns void
language plpgsql security definer set search_path = public as $$
declare t terrains;
begin
  select * into t from terrains where id = _ref('terrain', p_cle_terrain);
  if t.id is null or not _peut_saisir(p_match, p_cle) then raise exception 'cle invalide'; end if;
  update matchs set terrain_id = t.id, club_id = t.club_id, updated_at = now() where id = p_match and statut <> 'termine';
  if not found then raise exception 'match termine ou inconnu'; end if;
exception when unique_violation then raise exception 'ce court a deja un match non termine';
end $$;

-- « C'est moi » : un joueur inscrit se déclare dans un match (depuis le court ou avec une clé de saisie)
create or replace function identifier(p_match uuid, p_cle_joueur text, p_cle_acces text, p_camp int) returns void
language plpgsql security definer set search_path = public as $$
declare j uuid := _ref('joueur', p_cle_joueur);
begin
  if j is null or not _peut_saisir(p_match, p_cle_acces) or p_camp not in (0, 1) then raise exception 'cle invalide'; end if;
  insert into match_joueurs(match_id, joueur_id, camp, confirme) values (p_match, j, p_camp, true)
  on conflict (match_id, joueur_id) do update set camp = excluded.camp, confirme = true;
end $$;

-- ───────────────────────── score ─────────────────────────

-- Événement à notifier, déduit de l'état du match : debut, set1, set2…, interrompu, fin
create or replace function _evenement(m matchs) returns text
language plpgsql immutable as $$
declare n int := 0; i int := 0; s jsonb; a int; b int;
begin
  if m.statut = 'termine' then return 'fin'; end if;
  if m.statut = 'interrompu' then return 'interrompu'; end if;
  if m.statut <> 'en_cours' then return ''; end if;
  for s in select * from jsonb_array_elements(m.sets) loop
    a := (s->>0)::int; b := (s->>1)::int;
    if (i = 2 and m.format = '2sets_stb' and greatest(a, b) >= 10 and abs(a - b) >= 2)
       or (not (i = 2 and m.format = '2sets_stb') and ((greatest(a, b) >= 6 and abs(a - b) >= 2) or greatest(a, b) = 7)) then n := n + 1; end if;
    i := i + 1;
  end loop;
  return case when n = 0 then 'debut' else 'set' || n end;
end $$;

create or replace function maj_match(p_match uuid, p_cle text, p_sets jsonb, p_camp0 text, p_camp1 text, p_statut text, p_service int)
returns text language plpgsql security definer set search_path = public as $$
declare m matchs;
begin
  if not _peut_saisir(p_match, p_cle) then raise exception 'cle invalide'; end if;
  if not _sets_ok(p_sets) then raise exception 'sets invalides'; end if;
  if p_statut not in ('attente', 'en_cours', 'interrompu', 'termine') then raise exception 'statut invalide'; end if;
  update matchs set sets = p_sets,
    camp0 = case when p_camp0 is null then camp0 else _nettoie(p_camp0, 60) end,
    camp1 = case when p_camp1 is null then camp1 else _nettoie(p_camp1, 60) end,
    statut = p_statut, service = case when p_service in (0, 1) then p_service end,
    termine_at = case when p_statut = 'termine' then coalesce(termine_at, now()) end,
    updated_at = now()
  where id = p_match returning * into m;
  -- renvoie l'événement s'il n'a pas encore été notifié (le client appelle alors la fonction « notifier »)
  return case when _evenement(m) <> '' and _evenement(m) <> m.dernier_evt then _evenement(m) else '' end;
end $$;

create or replace function maj_service_match(p_match uuid, p_cle text, p_service int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not _peut_saisir(p_match, p_cle) then raise exception 'cle invalide'; end if;
  update matchs set service = case when p_service in (0, 1) then p_service end, updated_at = now() where id = p_match;
end $$;

-- Clé de saisie déléguée (lien ou QR à donner à un proche dans les tribunes)
create or replace function cle_delegation(p_match uuid, p_cle text) returns text
language plpgsql security definer set search_path = public as $$
begin
  if not _peut_saisir(p_match, p_cle) then raise exception 'cle invalide'; end if;
  return _cle('match', p_match);
end $$;

-- Ouvre un match par une clé quelconque qui donne le droit de saisir
create or replace function match_ouvrir(p_match uuid, p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m matchs;
begin
  if p_match is null then select * into m from matchs where id = _ref('match', p_cle);
  else select * into m from matchs where id = p_match; end if;
  if m.id is null or not _peut_saisir(m.id, p_cle) then raise exception 'cle invalide'; end if;
  return jsonb_build_object('match', to_jsonb(m),
    'terrain', (select jsonb_build_object('num', t.num, 'nom', t.nom) from terrains t where t.id = m.terrain_id),
    'club', (select jsonb_build_object('slug', c.slug, 'nom', c.nom) from clubs c where c.id = m.club_id),
    'rencontre', (select to_jsonb(r) from rencontres r where r.id = m.rencontre_id),
    'joueurs', (select coalesce(jsonb_agg(jsonb_build_object('pseudo', j.pseudo, 'nom', j.nom, 'camp', mj.camp)), '[]') from match_joueurs mj join joueurs j on j.id = mj.joueur_id where mj.match_id = m.id and mj.confirme));
end $$;

-- ───────────────────────── joueurs ─────────────────────────

create or replace function creer_joueur(p_pseudo text, p_nom text) returns text
language plpgsql security definer set search_path = public as $$
declare j uuid;
begin
  if (select count(*) from joueurs where created_at > now() - interval '1 hour') > 60 then
    raise exception 'trop de comptes crees, reessayez plus tard';
  end if;
  insert into joueurs(pseudo, nom) values (lower(btrim(p_pseudo)), _nettoie(p_nom, 60)) returning id into j;
  perform _cle('vue', j);
  return _cle('joueur', j);
exception when unique_violation then raise exception 'pseudo deja pris';
end $$;

-- Espace du joueur : profil, lien privé, matchs, demandes à valider
create or replace function moi(p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare j joueurs;
begin
  select * into j from joueurs where id = _ref('joueur', p_cle);
  if j.id is null then raise exception 'cle invalide'; end if;
  return jsonb_build_object('joueur', to_jsonb(j), 'vue', _cle('vue', j.id),
    'matchs', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]') from (
      select m.*, mj.camp as mon_camp, mj.confirme,
        (select jsonb_build_object('num', t.num, 'nom', t.nom) from terrains t where t.id = m.terrain_id) as terrain,
        (select c.nom from clubs c where c.id = m.club_id) as club_nom
      from matchs m left join match_joueurs mj on mj.match_id = m.id and mj.joueur_id = j.id
      where m.cree_par = j.id or mj.joueur_id = j.id order by m.created_at desc limit 100) x));
end $$;

create or replace function joueur_reglages(p_cle text, p_nom text, p_publique boolean, p_autorise_clubs boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  update joueurs set nom = _nettoie(p_nom, 60), publique = p_publique, autorise_clubs = p_autorise_clubs where id = _ref('joueur', p_cle);
  if not found then raise exception 'cle invalide'; end if;
end $$;

-- Supprime la page, l'historique personnel et les abonnements du joueur
create or replace function joueur_supprimer(p_cle text) returns void
language plpgsql security definer set search_path = public as $$
declare j uuid := _ref('joueur', p_cle);
begin
  if j is null then raise exception 'cle invalide'; end if;
  delete from matchs where cree_par = j and club_id is null;
  delete from cles where ref = j and type in ('joueur', 'vue');
  delete from joueurs where id = j;
end $$;

-- Crée un match personnel ; le créateur est identifié dans le camp 0
create or replace function joueur_match(p_cle text, p_camp0 text, p_camp1 text, p_contexte text, p_lieu text, p_format text, p_heure timestamptz)
returns uuid language plpgsql security definer set search_path = public as $$
declare j uuid := _ref('joueur', p_cle); m uuid;
begin
  if j is null then raise exception 'cle invalide'; end if;
  if (select count(*) from matchs where cree_par = j and created_at > now() - interval '1 day') > 30 then raise exception 'trop de matchs crees aujourd hui'; end if;
  insert into matchs(camp0, camp1, contexte, lieu, format, heure_prevue, cree_par)
    values (_nettoie(p_camp0, 60), _nettoie(p_camp1, 60), _nettoie(p_contexte, 60), _nettoie(p_lieu, 60), coalesce(p_format, '2sets_stb'), p_heure, j)
    returning id into m;
  insert into match_joueurs(match_id, joueur_id, camp) values (m, j, 0);
  return m;
end $$;

-- Valider ou refuser une demande d'identification (match ajouté par un capitaine), ou retirer un match de sa page
create or replace function ma_page_match(p_cle text, p_match uuid, p_garder boolean) returns void
language plpgsql security definer set search_path = public as $$
declare j uuid := _ref('joueur', p_cle);
begin
  if j is null then raise exception 'cle invalide'; end if;
  if p_garder then update match_joueurs set confirme = true where match_id = p_match and joueur_id = j;
  else
    delete from match_joueurs where match_id = p_match and joueur_id = j;
    delete from matchs where id = p_match and cree_par = j and club_id is null;
  end if;
end $$;

-- Page d'un joueur. Page publique : pseudo seul. Page privée : pseudo + clé de vue.
create or replace function page_joueur(p_pseudo text, p_vue text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare j joueurs;
begin
  select * into j from joueurs where pseudo = lower(btrim(p_pseudo));
  if j.id is null or (not j.publique and j.id is distinct from _ref('vue', p_vue)) then return null; end if;
  return jsonb_build_object('joueur', jsonb_build_object('id', j.id, 'pseudo', j.pseudo, 'nom', j.nom, 'publique', j.publique),
    'matchs', (select coalesce(jsonb_agg(x order by x.tri desc), '[]') from (
      select m.id, m.libelle, m.camp0, m.camp1, m.format, m.sets, m.service, m.statut, m.contexte, m.lieu, m.heure_prevue,
        m.updated_at, m.termine_at, m.created_at, mj.camp as camp_joueur, coalesce(m.heure_prevue, m.created_at) as tri,
        (select jsonb_build_object('num', t.num, 'nom', t.nom, 'site', (select s.nom from sites s where s.id = t.site_id)) from terrains t where t.id = m.terrain_id) as terrain,
        (select jsonb_build_object('slug', c.slug, 'nom', c.nom) from clubs c where c.id = m.club_id) as club
      from match_joueurs mj join matchs m on m.id = mj.match_id
      where mj.joueur_id = j.id and mj.confirme and not (m.masque and m.cree_par is distinct from j.id)
      order by coalesce(m.heure_prevue, m.created_at) desc limit 60) x));
end $$;

-- ───────────────────────── notifications ─────────────────────────

create or replace function push_abonner(p_pseudo text, p_vue text, p_endpoint text, p_p256dh text, p_auth text) returns void
language plpgsql security definer set search_path = public as $$
declare j joueurs;
begin
  select * into j from joueurs where pseudo = lower(btrim(p_pseudo));
  if j.id is null or (not j.publique and j.id is distinct from _ref('vue', p_vue)) then raise exception 'joueur inconnu'; end if;
  if p_endpoint !~ '^https://' or length(p_endpoint) > 1000 then raise exception 'abonnement invalide'; end if;
  if (select count(*) from push_abos where joueur_id = j.id) >= 200 then raise exception 'trop d abonnes'; end if;
  insert into push_abos(joueur_id, endpoint, p256dh, auth) values (j.id, p_endpoint, left(p_p256dh, 200), left(p_auth, 100))
  on conflict (joueur_id, endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth;
end $$;

create or replace function push_desabonner(p_pseudo text, p_endpoint text) returns void
language sql security definer set search_path = public as $$
  delete from push_abos where endpoint = p_endpoint and joueur_id = (select id from joueurs where pseudo = lower(btrim(p_pseudo)));
$$;

-- ───────────────────────── fréquentation par club ─────────────────────────

create or replace function compter_visite_club(p_slug text, p_page text) returns void
language plpgsql security definer set search_path = public as $$
declare c uuid;
begin
  if p_page not in ('tableau', 'tv', 'widget', 'saisie', 'joueur') then return; end if;
  select id into c from clubs where slug = p_slug;
  if c is null then return; end if;
  insert into visites_club(jour, club_id, page, n) values ((now() at time zone 'Europe/Paris')::date, c, p_page, 1)
  on conflict (jour, club_id, page) do update set n = visites_club.n + 1;
end $$;

create or replace function admin_stats_club(p_cle text) returns table(jour date, page text, n integer)
language plpgsql security definer set search_path = public as $$
declare c uuid := _club_admin(p_cle);
begin
  return query
    select v.jour, v.page, v.n from visites_club v where v.club_id = c and v.jour > current_date - 120
    union all
    -- l'ancien compteur (avant le multi-clubs) appartient au club historique
    select v.jour, v.page, v.n from visites v where exists (select 1 from clubs x where x.id = c and x.historique) and v.jour > current_date - 120
    order by 1 desc, 2;
end $$;

-- ───────────────────────── droits ─────────────────────────
revoke all on function _cle(text, uuid), _ref(text, text), _club_admin(text), _droit_rencontre(text, uuid), _peut_saisir(uuid, text) from public, anon, authenticated;
grant execute on function
  creer_club(text, text, int), admin_ouvrir(text), admin_club(text, text, jsonb), admin_installations(text, jsonb, jsonb),
  admin_rencontre(text, uuid, text, text, text, text, date, text), admin_rencontre_supprimer(text, uuid),
  admin_match(text, uuid, uuid, text, text, text, int, text, int, jsonb), admin_match_supprimer(text, uuid), admin_masquer(text, uuid, boolean),
  liberer_terrain(text, uuid), terrain_ouvrir(text), terrain_demarrer(text, text, text, text, text), placer_match(uuid, text, text),
  identifier(uuid, text, text, int), maj_match(uuid, text, jsonb, text, text, text, int), maj_service_match(uuid, text, int),
  cle_delegation(uuid, text), match_ouvrir(uuid, text), creer_joueur(text, text), moi(text), joueur_reglages(text, text, boolean, boolean),
  joueur_supprimer(text), joueur_match(text, text, text, text, text, text, timestamptz), ma_page_match(text, uuid, boolean),
  page_joueur(text, text), push_abonner(text, text, text, text, text), push_desabonner(text, text),
  compter_visite_club(text, text), admin_stats_club(text)
to anon, authenticated;

-- ───────────────────────── reprise de l'existant ─────────────────────────
-- Le club de l'ancien site devient le premier club. Les clés existantes (organisateur et QR des courts
-- déjà imprimés) sont reprises telles quelles : rien à réimprimer.
do $$
declare c uuid; r uuid; x record; t uuid; old rencontre;
begin
  if exists (select 1 from clubs where historique) then return; end if;
  insert into clubs(slug, nom, sponsors, historique)
    select 'tec', 'Tennis Erdre Chapelain', sponsors, true from rencontre where id = 1 returning id into c;
  insert into cles(type, ref, cle) select 'club', c, cle from secrets where nom = 'admin';
  for x in select num from courts order by num loop
    insert into terrains(club_id, num) values (c, x.num) returning id into t;
    insert into cles(type, ref, cle) select 'terrain', t, cle from secrets where nom = 'court' || x.num;
  end loop;
  -- la dernière rencontre jouée passe dans l'historique
  select * into old from rencontre where id = 1;
  insert into rencontres(club_id, titre, type, camp0, camp1, jour, statut, created_at)
    values (c, old.titre, 'equipes', old.club, old.visiteurs, (old.updated_at at time zone 'Europe/Paris')::date, 'terminee', old.updated_at)
    returning id into r;
  perform _cle('rencontre', r);
  insert into matchs(club_id, rencontre_id, terrain_id, ordre, libelle, camp0, camp1, sets, statut, created_at, updated_at, termine_at)
    select c, r, tt.id, co.num, co.libelle, co.joueur_club, co.joueur_vis, co.sets, 'termine', co.updated_at, co.updated_at, co.updated_at
    from courts co join terrains tt on tt.club_id = c and tt.num = co.num
    where co.num <= old.nb_courts and co.statut <> 'attente';
end $$;

-- ───────────────────────── ajouts (appliqués le 7 décembre 2026) ─────────────────────────

create or replace function admin_matchs(p_cle text, p_rencontre uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not _droit_rencontre(p_cle, p_rencontre) then raise exception 'cle invalide'; end if;
  return (select coalesce(jsonb_agg(x order by x.ordre, x.created_at), '[]') from (
    select m.*, (select num from terrains t where t.id = m.terrain_id) as court,
      (select coalesce(jsonb_agg(jsonb_build_object('pseudo', j.pseudo, 'nom', j.nom, 'camp', mj.camp, 'confirme', mj.confirme)), '[]')
         from match_joueurs mj join joueurs j on j.id = mj.joueur_id where mj.match_id = m.id) as joueurs
    from matchs m where m.rencontre_id = p_rencontre) x);
end $$;
create or replace function admin_rencontres(p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c uuid := _ref('club', p_cle); r uuid := _ref('rencontre', p_cle);
begin
  if c is null and r is null then raise exception 'cle invalide'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object('cle_capitaine', case when c is not null then _cle('rencontre', x.id) end) order by x.jour desc, x.created_at desc), '[]')
    from (select * from rencontres where (c is not null and club_id = c) or id = r order by jour desc limit 40) x);
end $$;
grant execute on function admin_matchs(text, uuid), admin_rencontres(text) to anon, authenticated;

-- Notifications : clés VAPID dans une table privée (aucune politique : lisible seulement avec la clé service)
create table if not exists config_serveur (nom text primary key, valeur text not null);
alter table config_serveur enable row level security;
-- insert into config_serveur values ('vapid_public', '…'), ('vapid_prive', '…'), ('site_url', 'https://bg3871.github.io/score-tennis/');
alter table push_abos add column if not exists echecs int not null default 0;

create or replace function push_abonner(p_pseudo text, p_vue text, p_endpoint text, p_p256dh text, p_auth text) returns void
language plpgsql security definer set search_path = public as $$
declare j joueurs;
begin
  select * into j from joueurs where pseudo = lower(btrim(p_pseudo));
  if j.id is null or (not j.publique and j.id is distinct from _ref('vue', p_vue)) then raise exception 'joueur inconnu'; end if;
  if p_endpoint !~ '^https://' or length(p_endpoint) > 1000 then raise exception 'abonnement invalide'; end if;
  if (select count(*) from push_abos where joueur_id = j.id) >= 200 then raise exception 'trop d abonnes'; end if;
  insert into push_abos(joueur_id, endpoint, p256dh, auth) values (j.id, p_endpoint, left(p_p256dh, 200), left(p_auth, 100))
  on conflict (joueur_id, endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth, echecs = 0;
end $$;
create or replace function push_desabonner(p_pseudo text, p_endpoint text) returns void
language sql security definer set search_path = public as $$
  update push_abos set echecs = 99 where endpoint = p_endpoint and joueur_id = (select id from joueurs where pseudo = lower(btrim(p_pseudo)));
$$;

-- Réservé à la fonction serveur « notifier » (clé service) : prend l'événement à notifier une seule fois
create or replace function prendre_evenement(p_match uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m matchs; e text;
begin
  if coalesce(current_setting('request.jwt.claims', true)::jsonb->>'role', '') <> 'service_role' then raise exception 'interdit'; end if;
  select * into m from matchs where id = p_match for update;
  if m.id is null then return null; end if;
  e := _evenement(m);
  if e = '' or e = m.dernier_evt then return null; end if;
  update matchs set dernier_evt = e where id = m.id;
  return jsonb_build_object('evt', e, 'camp0', m.camp0, 'camp1', m.camp1, 'sets', m.sets, 'format', m.format,
    'terrain', (select jsonb_build_object('num', t.num, 'club', c.nom) from terrains t join clubs c on c.id = t.club_id where t.id = m.terrain_id),
    'lieu', m.lieu,
    'joueurs', (select coalesce(jsonb_agg(jsonb_build_object('pseudo', j.pseudo, 'nom', j.nom, 'camp', mj.camp,
        'vue', case when j.publique then null else (select cle from cles where type = 'vue' and ref = j.id) end,
        'abos', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'endpoint', a.endpoint, 'p256dh', a.p256dh, 'auth', a.auth)), '[]') from push_abos a where a.joueur_id = j.id and a.echecs < 3))), '[]')
      from match_joueurs mj join joueurs j on j.id = mj.joueur_id where mj.match_id = m.id and mj.confirme));
end $$;
create or replace function push_echec(p_id uuid, p_definitif boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('request.jwt.claims', true)::jsonb->>'role', '') <> 'service_role' then raise exception 'interdit'; end if;
  update push_abos set echecs = case when p_definitif then 99 else echecs + 1 end where id = p_id;
end $$;
create or replace function push_ok(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('request.jwt.claims', true)::jsonb->>'role', '') <> 'service_role' then raise exception 'interdit'; end if;
  update push_abos set echecs = 0 where id = p_id and echecs > 0;
end $$;
