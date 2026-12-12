// Données d'un club pour le tableau public et l'écran TV : courts, matchs du moment, rencontres.
import { sb, param, CLUB_DEFAUT, gagnantMatch, carteMatch, esc, ilYa, lien } from "./common.js?v=6";

export const slugClub = () => (param("club") || CLUB_DEFAUT).toLowerCase();
const RECENT_H = 6;   // un match terminé reste affiché sur son court pendant 6 h (puis il passe dans les résultats)

// Charge tout ce qu'il faut ; renvoie null si le club n'existe pas
export async function chargerClub(slug) {
  const { data: club, error } = await sb.from("clubs").select("*").eq("slug", slug).maybeSingle();
  if (error) throw error;
  if (!club) return null;
  const depuis = new Date(Date.now() - RECENT_H * 3600e3).toISOString();
  const [s, t, r, m] = await Promise.all([
    sb.from("sites").select("*").eq("club_id", club.id).order("ordre"),
    sb.from("terrains").select("*").eq("club_id", club.id).order("num"),
    sb.from("rencontres").select("*").eq("club_id", club.id).neq("statut", "terminee").order("jour"),
    sb.from("matchs").select("*").eq("club_id", club.id).or(`statut.neq.termine,updated_at.gte.${depuis}`).order("ordre"),
  ]);
  for (const x of [s, t, r, m]) if (x.error) throw x.error;
  return { club, sites: s.data, terrains: t.data, rencontres: r.data, matchs: m.data };
}

export async function chargerResultats(clubId, n = 15) {
  const { data } = await sb.from("rencontres").select("*").eq("club_id", clubId).eq("statut", "terminee").order("jour", { ascending: false }).limit(n);
  return data || [];
}
export async function matchsRencontre(id) {
  const { data } = await sb.from("matchs").select("*").eq("rencontre_id", id).order("ordre");
  return data || [];
}

// Ce qu'affiche chaque court : son match non terminé, sinon son dernier match terminé récent
export function parCourt(D) {
  const res = {};
  for (const t of D.terrains) {
    const ms = D.matchs.filter((m) => m.terrain_id === t.id && !m.masque);
    res[t.id] = ms.find((m) => m.statut !== "termine") || ms.filter((m) => m.statut === "termine").sort((a, b) => b.updated_at.localeCompare(a.updated_at))[0] || null;
  }
  return res;
}
// Score d'une rencontre par équipes : matchs gagnés par chaque camp
export function totalRencontre(r, matchs) {
  const tot = [0, 0];
  matchs.filter((m) => m.rencontre_id === r.id && m.statut === "termine").forEach((m) => { const g = gagnantMatch(m); if (g >= 0) tot[g]++; });
  return tot;
}
// Noms à afficher : pour une rencontre par équipes, les équipes en gros et les joueurs en petit
export function nomsMatch(m, rencontres) {
  const r = rencontres.find((x) => x.id === m.rencontre_id);
  if (r && r.type === "equipes" && r.camp0) return { noms: [r.camp0, r.camp1 || "Visiteurs"], sous: [m.camp0, m.camp1], r };
  return { noms: [m.camp0 || "—", m.camp1 || "—"], sous: null, r };
}

export function carteCourt(t, m, D, opts = {}) {
  const site = D.sites.length > 1 ? "" : "";
  const titre = `Court ${t.num}${t.nom ? " · " + esc(t.nom) : ""}${m && m.libelle ? " · " + esc(m.libelle) : ""}${site}`;
  if (!m) return `<div class="carte libre"><div class="tete"><b>${titre}</b><span class="badge">Libre</span></div><p class="aide">Aucun match pour l'instant.</p></div>`;
  const { noms, sous } = nomsMatch(m, D.rencontres);
  const pied = (opts.pied || "") + (m.statut === "attente" ? "" : "Mis à jour " + ilYa(m.updated_at));
  return carteMatch(m, { titre, noms, sous, pied: opts.tv ? "" : pied, lien: opts.lien || "", classe: opts.classe || "" });
}

export function groupesSites(D) {
  const g = D.sites.map((s) => ({ nom: s.nom, terrains: D.terrains.filter((t) => t.site_id === s.id) })).filter((x) => x.terrains.length);
  const sans = D.terrains.filter((t) => !t.site_id || !D.sites.some((s) => s.id === t.site_id));
  if (sans.length) g.push({ nom: g.length ? "Autres courts" : "", terrains: sans });
  return g;
}

export function ecouterClub(clubId, surChangement) {
  return sb.channel("club-" + clubId)
    .on("postgres_changes", { event: "*", schema: "public", table: "matchs", filter: "club_id=eq." + clubId }, surChangement)
    .on("postgres_changes", { event: "*", schema: "public", table: "rencontres", filter: "club_id=eq." + clubId }, surChangement)
    .on("postgres_changes", { event: "UPDATE", schema: "public", table: "clubs", filter: "id=eq." + clubId }, surChangement)
    .subscribe((s) => { if (s === "SUBSCRIBED") surChangement(); });
}
export const lienClub = (page, slug, extra) => lien(page, { ...(slug === CLUB_DEFAUT ? {} : { club: slug }), ...(extra || {}) });
