-- Suis mon match, étape e : Pass joueur et abonnement club (décisions du 2026-12-13).
-- Uniquement des ajouts de colonnes et des fonctions remplacées (aucune suppression).
--
-- Règle : un match apparaît sur la page d'un joueur et déclenche les alertes de ses proches (« suivi automatique »)
--   - tant que le Pass n'est pas obligatoire (config_serveur.pass_obligatoire <> 'oui' : phase de test, tout est gratuit) ;
--   - ou si le joueur a un Pass en cours (joueurs.pass_jusqu > now()) ;
--   - ou si le match se joue sur un court d'un club abonné (clubs.abonne_jusqu > now()), pour tous les joueurs, visiteurs compris ;
--   - ou s'il fait partie des 3 premiers matchs d'essai du joueur (comptés à partir de config_serveur.essai_depuis) ;
--   - ou s'il date d'avant l'ouverture du Pass (l'historique reste visible).
-- Sinon, le joueur partage le lien du match (m.html?id=…) à chaque fois.
-- Créer un match hors club équipé (saisie depuis son téléphone) demande le Pass ou un match d'essai restant.

alter table joueurs add column if not exists pass_jusqu timestamptz;
alter table clubs add column if not exists abonne_jusqu timestamptz;
insert into config_serveur(nom, valeur) values ('pass_obligatoire', 'non') on conflict (nom) do nothing;

create or replace function _pass_obligatoire() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select valeur from config_serveur where nom = 'pass_obligatoire'), 'non') = 'oui';
$$;

create or replace function _essai_depuis() returns timestamptz
language sql stable security definer set search_path = public as $$
  select coalesce((select valeur::timestamptz from config_serveur where nom = 'essai_depuis'), '2000-01-01'::timestamptz);
$$;

create or replace function _club_abonne(p_club uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from clubs where id = p_club and abonne_jusqu > now());
$$;

-- Les 3 matchs d'essai d'un joueur : ses 3 premiers matchs (depuis l'ouverture du Pass) hors courts de clubs abonnés
create or replace function _matchs_essai(p_joueur uuid) returns setof uuid
language sql stable security definer set search_path = public as $$
  select m.id from match_joueurs mj join matchs m on m.id = mj.match_id
  where mj.joueur_id = p_joueur and mj.confirme and m.created_at >= _essai_depuis()
    and not (m.terrain_id is not null and _club_abonne(m.club_id))
  order by m.created_at, m.id limit 3;
$$;

create or replace function _suivi_auto(p_match uuid, p_joueur uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select not _pass_obligatoire()
    or exists (select 1 from joueurs where id = p_joueur and pass_jusqu > now())
    or exists (select 1 from matchs m where m.id = p_match
               and ((m.terrain_id is not null and _club_abonne(m.club_id)) or m.created_at < _essai_depuis()))
    or p_match in (select _matchs_essai(p_joueur));
$$;

create or replace function _pass_infos(p_joueur uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('obligatoire', _pass_obligatoire(), 'actif', coalesce(j.pass_jusqu > now(), false),
    'jusqu', j.pass_jusqu, 'essai_total', 3, 'essai_utilises', (select count(*) from _matchs_essai(j.id)), 'prix', 2.99)
  from joueurs j where j.id = p_joueur;
$$;

-- Espace du joueur : + état du Pass, + « suivi » par match
create or replace function moi(p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare j joueurs;
begin
  select * into j from joueurs where id = _ref('joueur', p_cle);
  if j.id is null then raise exception 'cle invalide'; end if;
  return jsonb_build_object('joueur', to_jsonb(j), 'vue', _cle('vue', j.id), 'pass', _pass_infos(j.id),
    'matchs', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]') from (
      select m.*, mj.camp as mon_camp, mj.confirme, _suivi_auto(m.id, j.id) as suivi,
        (select jsonb_build_object('num', t.num, 'nom', t.nom) from terrains t where t.id = m.terrain_id) as terrain,
        (select c.nom from clubs c where c.id = m.club_id) as club_nom
      from matchs m left join match_joueurs mj on mj.match_id = m.id and mj.joueur_id = j.id
      where m.cree_par = j.id or mj.joueur_id = j.id order by m.created_at desc limit 100) x));
end $$;

-- Match hors club : Pass ou match d'essai restant
create or replace function joueur_match(p_cle text, p_camp0 text, p_camp1 text, p_contexte text, p_lieu text, p_format text, p_heure timestamptz)
returns uuid language plpgsql security definer set search_path = public as $$
declare j uuid := _ref('joueur', p_cle); m uuid;
begin
  if j is null then raise exception 'cle invalide'; end if;
  if _pass_obligatoire() and not exists (select 1 from joueurs where id = j and pass_jusqu > now())
     and (select count(*) from _matchs_essai(j)) >= 3 then raise exception 'pass requis'; end if;
  if (select count(*) from matchs where cree_par = j and created_at > now() - interval '1 day') > 30 then raise exception 'trop de matchs crees aujourd hui'; end if;
  insert into matchs(camp0, camp1, contexte, lieu, format, heure_prevue, cree_par)
    values (_nettoie(p_camp0, 60), _nettoie(p_camp1, 60), _nettoie(p_contexte, 60), _nettoie(p_lieu, 60), coalesce(p_format, '2sets_stb'), p_heure, j)
    returning id into m;
  insert into match_joueurs(match_id, joueur_id, camp) values (m, j, 0);
  return m;
end $$;

-- Page publique du joueur : seulement les matchs suivis automatiquement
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
      where mj.joueur_id = j.id and mj.confirme and not (m.masque and m.cree_par is distinct from j.id) and _suivi_auto(m.id, j.id)
      order by coalesce(m.heure_prevue, m.created_at) desc limit 60) x));
end $$;

-- Alertes des proches : seulement pour les matchs suivis automatiquement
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
      from match_joueurs mj join joueurs j on j.id = mj.joueur_id where mj.match_id = m.id and mj.confirme and _suivi_auto(m.id, j.id)));
end $$;

-- Lien d'un seul match (ce que le joueur sans Pass envoie à ses proches)
create or replace function page_match(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', m.id, 'libelle', m.libelle, 'camp0', m.camp0, 'camp1', m.camp1, 'format', m.format, 'sets', m.sets,
    'service', m.service, 'statut', m.statut, 'contexte', m.contexte, 'lieu', m.lieu, 'heure_prevue', m.heure_prevue,
    'updated_at', m.updated_at, 'termine_at', m.termine_at,
    'terrain', (select jsonb_build_object('num', t.num, 'nom', t.nom) from terrains t where t.id = m.terrain_id),
    'club', (select jsonb_build_object('slug', c.slug, 'nom', c.nom) from clubs c where c.id = m.club_id))
  from matchs m where m.id = p_id;
$$;

grant execute on function page_match(uuid) to anon, authenticated;

-- Pour ouvrir la vente (après le test de janvier) :
--   insert into config_serveur values ('essai_depuis', now()::text) on conflict (nom) do update set valeur = excluded.valeur;
--   update config_serveur set valeur = 'oui' where nom = 'pass_obligatoire';
-- Pass donné à la main (avant Stripe) : update joueurs set pass_jusqu = now() + interval '12 months' where pseudo = '…';
-- Club abonné à la main : update clubs set abonne_jusqu = now() + interval '12 months' where slug = '…';
