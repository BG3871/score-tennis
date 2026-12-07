-- Suis mon match, partie B : à lancer AU MOMENT de la mise en ligne des nouvelles pages.
-- Garde l'ancien affichage à jour (bloc WordPress du site du club, pages restées en cache sur les téléphones) :
-- les tables historiques rencontre / courts deviennent un simple reflet des matchs du club historique.
-- Aucune suppression : uniquement des mises à jour.

create or replace function _sync_ancien_match() returns trigger
language plpgsql security definer set search_path = public as $$
declare t terrains; r rencontres;
begin
  if new.terrain_id is null or not exists (select 1 from clubs where id = new.club_id and historique) then return new; end if;
  select * into t from terrains where id = new.terrain_id;
  -- un match terminé ne remplace pas un autre match en cours sur le même court
  if new.statut = 'termine' and exists (select 1 from matchs where terrain_id = t.id and statut <> 'termine' and id <> new.id) then return new; end if;
  insert into courts(num) values (t.num) on conflict do nothing;
  update courts set libelle = new.libelle, joueur_club = new.camp0, joueur_vis = new.camp1, sets = new.sets,
    statut = case new.statut when 'interrompu' then 'en_cours' else new.statut end, service = new.service, updated_at = now()
  where num = t.num;
  select * into r from rencontres where id = new.rencontre_id;
  update rencontre set titre = coalesce(r.titre, titre), club = coalesce(nullif(r.camp0, ''), club), visiteurs = coalesce(nullif(r.camp1, ''), visiteurs),
    nb_courts = greatest(nb_courts, t.num), updated_at = now()
  where id = 1;
  return new;
end $$;

create or replace function _sync_ancien_rencontre() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.statut <> 'en_cours' or old.statut = 'en_cours' or not exists (select 1 from clubs where id = new.club_id and historique) then return new; end if;
  -- une nouvelle rencontre démarre : l'ancien tableau repart à zéro avec les nouvelles équipes
  update rencontre set titre = new.titre, club = coalesce(nullif(new.camp0, ''), 'Club'), visiteurs = coalesce(nullif(new.camp1, ''), 'Visiteurs'),
    nb_courts = (select count(*) from terrains where club_id = new.club_id), updated_at = now() where id = 1;
  update courts set sets = '[[0,0],[0,0],[0,0]]', joueur_club = '', joueur_vis = '', libelle = '', statut = 'attente', service = null, updated_at = now() where num > 0;
  return new;
end $$;

create or replace function _sync_ancien_club() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.historique then update rencontre set sponsors = new.sponsors, updated_at = now() where id = 1; end if;
  return new;
end $$;

create trigger matchs_sync_ancien after insert or update on matchs for each row execute function _sync_ancien_match();
create trigger rencontres_sync_ancien after update on rencontres for each row execute function _sync_ancien_rencontre();
create trigger clubs_sync_ancien after update on clubs for each row execute function _sync_ancien_club();

-- Les anciennes pages de saisie restées ouvertes écrivent désormais dans le match du court
create or replace function maj_court(p_num integer, p_cle text, p_sets jsonb, p_joueur_club text, p_joueur_vis text, p_statut text)
returns void language plpgsql security definer set search_path = public as $$
declare t terrains; m uuid;
begin
  select tt.* into t from terrains tt join clubs c on c.id = tt.club_id and c.historique where tt.num = p_num;
  if t.id is null or not exists (select 1 from cles where cle = p_cle and ((type = 'terrain' and ref = t.id) or (type = 'club' and ref = t.club_id))) then
    raise exception 'cle invalide';
  end if;
  if not _sets_ok(p_sets) then raise exception 'sets invalides'; end if;
  select id into m from matchs where terrain_id = t.id and statut <> 'termine';
  if m is null then
    insert into matchs(club_id, terrain_id, camp0, camp1) values (t.club_id, t.id, '', '') returning id into m;
  end if;
  update matchs set sets = p_sets, camp0 = _nettoie(p_joueur_club, 60), camp1 = _nettoie(p_joueur_vis, 60),
    statut = case when p_statut in ('attente', 'en_cours', 'termine') then p_statut else statut end,
    termine_at = case when p_statut = 'termine' then coalesce(termine_at, now()) end, updated_at = now()
  where id = m;
end $$;

create or replace function maj_service(p_num integer, p_cle text, p_service integer)
returns void language plpgsql security definer set search_path = public as $$
declare t terrains;
begin
  select tt.* into t from terrains tt join clubs c on c.id = tt.club_id and c.historique where tt.num = p_num;
  if t.id is null or not exists (select 1 from cles where cle = p_cle and ((type = 'terrain' and ref = t.id) or (type = 'club' and ref = t.club_id))) then
    raise exception 'cle invalide';
  end if;
  update matchs set service = case when p_service in (0, 1) then p_service end, updated_at = now() where terrain_id = t.id and statut <> 'termine';
end $$;
