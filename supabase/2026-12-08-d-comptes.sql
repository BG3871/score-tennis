-- Suis mon match : comptes (connexion par code reçu par e-mail, Supabase Auth)
-- Principe : un compte connecté retrouve ses clés (page joueur, club organisé, rencontre de capitaine).
-- Les fonctions existantes restent inchangées : elles vérifient toujours la clé.
-- Les anciens liens peuvent être coupés en régénérant la clé (regenerer_cle).

-- Pas de clé étrangère vers auth.users ni vers rencontres : un compte ou une rencontre supprimés laissent
-- simplement une ligne orpheline, ignorée par les fonctions (et rien ne bloque leur suppression).
alter table joueurs add column if not exists user_id uuid unique;

create table if not exists club_membres (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references clubs,
  email text not null check (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  user_id uuid,
  role text not null default 'organisateur' check (role in ('organisateur', 'capitaine')),
  rencontre_id uuid,
  actif boolean not null default true,
  created_at timestamptz not null default now(),
  check ((role = 'capitaine') = (rencontre_id is not null))
);
create unique index if not exists club_membres_unique
  on club_membres (club_id, email, coalesce(rencontre_id, '00000000-0000-0000-0000-000000000000'::uuid));
alter table club_membres enable row level security;   -- aucune lecture directe : tout passe par les fonctions

-- Utilisateur connecté (adresse confirmée), sinon erreur
create or replace function _moi_uid() returns uuid
language plpgsql stable security definer set search_path = public as $$
declare u uuid := auth.uid();
begin
  if u is null or not exists (select 1 from auth.users where id = u and email_confirmed_at is not null) then
    raise exception 'connexion requise';
  end if;
  return u;
end $$;
create or replace function _moi_email() returns text
language sql stable security definer set search_path = public as $$
  select lower(email) from auth.users where id = auth.uid() and email_confirmed_at is not null;
$$;

-- Tout ce à quoi le compte connecté a accès (accepte au passage les invitations reçues à son adresse)
create or replace function mes_acces() returns jsonb
language plpgsql security definer set search_path = public as $$
declare u uuid := _moi_uid(); e text := _moi_email();
begin
  update club_membres set user_id = u where user_id is null and email = e and actif;
  return jsonb_build_object(
    'email', e,
    'joueur', (select jsonb_build_object('pseudo', j.pseudo, 'nom', j.nom, 'cle', _cle('joueur', j.id)) from joueurs j where j.user_id = u),
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object(
        'slug', c.slug, 'nom', c.nom, 'role', m.role,
        'rencontre', case when m.rencontre_id is not null then (select r.titre || ' · ' || to_char(r.jour, 'DD/MM') from rencontres r where r.id = m.rencontre_id) end,
        'cle', case when m.role = 'organisateur' then _cle('club', c.id) else _cle('rencontre', m.rencontre_id) end)
        order by c.nom, m.role desc), '[]'::jsonb)
      from club_membres m join clubs c on c.id = m.club_id
      left join rencontres r on r.id = m.rencontre_id
      where m.user_id = u and m.actif and (m.rencontre_id is null or r.statut <> 'terminee')));
end $$;

-- Rattache à mon compte la page joueur ouverte sur ce téléphone
create or replace function lier_joueur(p_cle text) returns void
language plpgsql security definer set search_path = public as $$
declare u uuid := _moi_uid(); j joueurs;
begin
  select * into j from joueurs where id = _ref('joueur', p_cle);
  if j.id is null then raise exception 'cle invalide'; end if;
  if j.user_id = u then return; end if;
  if j.user_id is not null then raise exception 'page deja liee a un autre compte'; end if;
  if exists (select 1 from joueurs where user_id = u) then raise exception 'compte deja lie a une autre page'; end if;
  update joueurs set user_id = u where id = j.id;
end $$;

-- Création d'une page joueur : il faut désormais être connecté
create or replace function creer_joueur(p_pseudo text, p_nom text) returns text
language plpgsql security definer set search_path = public as $$
declare u uuid := _moi_uid(); j uuid;
begin
  if exists (select 1 from joueurs where user_id = u) then raise exception 'compte deja lie a une autre page'; end if;
  if (select count(*) from joueurs where created_at > now() - interval '1 hour') > 60 then
    raise exception 'trop de comptes crees, reessayez plus tard';
  end if;
  insert into joueurs(pseudo, nom, user_id) values (lower(btrim(p_pseudo)), _nettoie(p_nom, 60), u) returning id into j;
  perform _cle('vue', j);
  return _cle('joueur', j);
exception when unique_violation then raise exception 'pseudo deja pris';
end $$;

-- Création d'un club : il faut être connecté, le créateur devient organisateur
create or replace function creer_club(p_nom text, p_slug text, p_nb_terrains int default 4)
returns jsonb language plpgsql security definer set search_path = public as $$
declare u uuid := _moi_uid(); c uuid;
begin
  if p_nb_terrains not between 1 and 60 then raise exception 'nombre de courts invalide'; end if;
  if (select count(*) from clubs where created_at > now() - interval '1 hour') > 20 then
    raise exception 'trop de clubs créés, réessayez plus tard';
  end if;
  insert into clubs(nom, slug) values (_nettoie(p_nom, 80), lower(btrim(p_slug))) returning id into c;
  for i in 1..p_nb_terrains loop insert into terrains(club_id, num) values (c, i); end loop;
  insert into club_membres(club_id, email, user_id, role) values (c, _moi_email(), u, 'organisateur');
  return jsonb_build_object('slug', lower(btrim(p_slug)), 'cle', _cle('club', c));
exception when unique_violation then raise exception 'adresse de club deja prise';
end $$;

-- L'organisateur qui ouvre son ancien lien en étant connecté devient membre organisateur
create or replace function club_lier_compte(p_cle text) returns void
language plpgsql security definer set search_path = public as $$
declare u uuid := _moi_uid(); c uuid := _club_admin(p_cle);
begin
  insert into club_membres(club_id, email, user_id, role) values (c, _moi_email(), u, 'organisateur')
  on conflict (club_id, email, coalesce(rencontre_id, '00000000-0000-0000-0000-000000000000'::uuid))
  do update set user_id = excluded.user_id, actif = true, role = 'organisateur';
end $$;

-- Accès au club (organisateur seulement)
create or replace function club_membres_liste(p_cle text) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'email', m.email, 'role', m.role, 'connecte', m.user_id is not null,
      'moi', m.user_id = auth.uid(),
      'rencontre', (select r.titre || ' · ' || to_char(r.jour, 'DD/MM') from rencontres r where r.id = m.rencontre_id))
    order by m.role desc, m.email), '[]'::jsonb)
  from club_membres m where m.club_id = _club_admin(p_cle) and m.actif
    and (m.rencontre_id is null or exists (select 1 from rencontres r where r.id = m.rencontre_id));
$$;

create or replace function club_inviter(p_cle text, p_email text, p_role text, p_rencontre uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare c uuid := _club_admin(p_cle); e text := lower(btrim(p_email));
begin
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'adresse e-mail invalide'; end if;
  if p_role not in ('organisateur', 'capitaine') then raise exception 'role invalide'; end if;
  if p_role = 'capitaine' and not exists (select 1 from rencontres where id = p_rencontre and club_id = c) then
    raise exception 'rencontre invalide';
  end if;
  if (select count(*) from club_membres where club_id = c and actif) >= 100 then raise exception 'trop de membres'; end if;
  insert into club_membres(club_id, email, role, rencontre_id, user_id)
  values (c, e, p_role, case when p_role = 'capitaine' then p_rencontre end,
          (select id from auth.users where lower(email) = e and email_confirmed_at is not null))
  on conflict (club_id, email, coalesce(rencontre_id, '00000000-0000-0000-0000-000000000000'::uuid))
  do update set actif = true, role = excluded.role;
end $$;

create or replace function club_retirer(p_cle text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare c uuid := _club_admin(p_cle); m club_membres;
begin
  select * into m from club_membres where id = p_id and club_id = c and actif;
  if m.id is null then raise exception 'acces introuvable'; end if;
  if m.role = 'organisateur' and (select count(*) from club_membres where club_id = c and actif and role = 'organisateur') <= 1 then
    raise exception 'dernier organisateur';
  end if;
  update club_membres set actif = false where id = m.id;
end $$;

-- Nouvelle clé : l'ancien lien (ou QR code) cesse de fonctionner.
-- Club : 'club' (lien organisateur), 'rencontre' (lien capitaine). Joueur : 'joueur' (autres appareils), 'vue' (lien privé).
create or replace function regenerer_cle(p_cle text, p_type text, p_ref uuid default null) returns text
language plpgsql security definer set search_path = public as $$
declare c uuid := _ref('club', p_cle); j uuid := _ref('joueur', p_cle); cible uuid;
begin
  if p_type = 'club' and c is not null then cible := c;
  elsif p_type = 'rencontre' and c is not null and exists (select 1 from rencontres where id = p_ref and club_id = c) then cible := p_ref;
  elsif p_type in ('joueur', 'vue') and j is not null then cible := j;
  else raise exception 'cle invalide';
  end if;
  update cles set cle = encode(extensions.gen_random_bytes(9), 'hex') where type = p_type and ref = cible;
  return _cle(p_type, cible);
end $$;

grant execute on function mes_acces(), lier_joueur(text), creer_joueur(text, text), creer_club(text, text, int),
  club_lier_compte(text), club_membres_liste(text), club_inviter(text, text, text, uuid), club_retirer(text, uuid),
  regenerer_cle(text, text, uuid) to anon, authenticated;
