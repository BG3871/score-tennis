-- Suis mon match, partie C : les fonctions qui suppriment des données à la demande
-- (retirer un court, clôturer une rencontre, supprimer un match ou un compte joueur).
-- Leur création demande une confirmation manuelle : à coller dans Supabase > SQL Editor > Run.
-- Sans elles, le reste fonctionne ; seuls ces boutons renvoient une erreur.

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

create or replace function admin_match_supprimer(p_cle text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r uuid;
begin
  select rencontre_id into r from matchs where id = p_id;
  if r is null or not _droit_rencontre(p_cle, r) then raise exception 'cle invalide'; end if;
  delete from matchs where id = p_id;
end $$;

create or replace function joueur_supprimer(p_cle text) returns void
language plpgsql security definer set search_path = public as $$
declare j uuid := _ref('joueur', p_cle);
begin
  if j is null then raise exception 'cle invalide'; end if;
  delete from matchs where cree_par = j and club_id is null;
  delete from cles where ref = j and type in ('joueur', 'vue');
  delete from joueurs where id = j;
end $$;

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

grant execute on function admin_installations(text, jsonb, jsonb), admin_rencontre(text, uuid, text, text, text, text, date, text),
  admin_rencontre_supprimer(text, uuid), admin_match_supprimer(text, uuid), joueur_supprimer(text), ma_page_match(text, uuid, boolean)
to anon, authenticated;
