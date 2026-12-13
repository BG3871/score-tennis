const { createClient } = window.supabase;
import { SUPABASE_URL, SUPABASE_ANON } from "./config.js";
export const sb = createClient(SUPABASE_URL, SUPABASE_ANON, { auth: { persistSession: true, storageKey: "smm-session" } });
export const NOM_APPLI = "Suis mon match";
export const CLUB_DEFAUT = "tec";   // club de l'ancien site : les anciens liens sans ?club= l'affichent

// ───── règles de score (jeux par set) ─────
// format : "2sets_stb" (2 sets + super tie-break), "3sets", "1set"
export const FORMATS = { "2sets_stb": "2 sets + super tie-break", "3sets": "3 sets", "1set": "1 set" };
export const nbSets = (format) => (format === "1set" ? 1 : 3);
const estSTB = (idx, format) => idx === 2 && (format || "2sets_stb") === "2sets_stb";

// Un set est gagné : 6 jeux avec 2 d'écart, 7 jeux (tie-break), ou super tie-break (10+ avec 2 d'écart)
export function gagnantSet(a, b, idx, format) {
  if (estSTB(idx, format)) return Math.max(a, b) >= 10 && Math.abs(a - b) >= 2 ? (a > b ? 0 : 1) : -1;
  if ((a >= 6 && a - b >= 2) || (a === 7 && b <= 6)) return 0;
  if ((b >= 6 && b - a >= 2) || (b === 7 && a <= 6)) return 1;
  return -1;
}
export function setsGagnes(sets, format) {
  const r = [0, 0];
  (sets || []).forEach(([a, b], i) => { const g = gagnantSet(a, b, i, format); if (g >= 0) r[g]++; });
  return r;
}
// Vainqueur : 0, 1, ou -1 si pas encore décidé (compatible avec l'ancien format « court »)
export function gagnantMatch(m) {
  const f = m.format || "2sets_stb", besoin = f === "1set" ? 1 : 2;
  const [c, v] = setsGagnes(m.sets, f);
  if (m.statut !== "termine") return c >= besoin ? 0 : v >= besoin ? 1 : -1;
  return c > v ? 0 : v > c ? 1 : -1;
}
export function setsAffiches(m) {
  const n = nbSets(m.format);
  return (m.sets || []).slice(0, n).filter((s, i) => i < Math.min(2, n) || s[0] + s[1] > 0);
}
export const STATUTS = { attente: "À venir", en_cours: "En cours", interrompu: "Interrompu", termine: "Terminé" };

export function esc(s) { return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]); }
export function ilYa(iso) {
  const s = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
  if (s < 60) return "à l'instant";
  if (s < 3600) return `il y a ${Math.floor(s / 60)} min`;
  const d = new Date(iso), auj = new Date();
  const h = d.toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" });
  return d.toDateString() === auj.toDateString() ? h : d.toLocaleDateString("fr-FR", { day: "numeric", month: "short" }) + " " + h;
}
export const jourFr = (j) => new Date(j + (j.length === 10 ? "T12:00" : "")).toLocaleDateString("fr-FR", { weekday: "long", day: "numeric", month: "long" });
export const $ = (id) => document.getElementById(id);
export const param = (k) => new URLSearchParams(location.search).get(k);
export const lien = (page, params) => { const u = new URL(page, location.href); Object.entries(params || {}).forEach(([k, v]) => v != null && v !== "" && u.searchParams.set(k, v)); return u.href; };
export const erreurLisible = (e) => {
  const m = (e && (e.message || e.error_description)) || String(e || "");
  const T = { "cle invalide": "Ce lien n'est pas (ou plus) valide.", "cle organisateur invalide": "Lien organisateur non valide.",
    "pseudo deja pris": "Ce pseudo est déjà pris, choisissez-en un autre.", "adresse de club deja prise": "Cette adresse de club est déjà prise.",
    "ce court a deja un match non termine": "Ce court a déjà un match en cours. Il faut d'abord le terminer ou libérer le court.",
    "connexion requise": "Connectez-vous d'abord avec votre adresse e-mail.",
    "vente fermee": "Le paiement n'est pas encore ouvert.", "club deja abonne": "Ce club est déjà abonné.",
    "erreur du serveur de paiement": "Le paiement n'a pas pu démarrer. Réessayez dans un instant.",
    "pass requis": "Vos 3 matchs d'essai sont utilisés : le Pass permet de saisir vos matchs hors club équipé.",
    "page deja liee a un autre compte": "Cette page est déjà rattachée à un autre compte.",
    "compte deja lie a une autre page": "Votre compte a déjà une page joueur.",
    "dernier organisateur": "Il faut garder au moins un organisateur.", "adresse e-mail invalide": "Adresse e-mail invalide.",
    "Token has expired or is invalid": "Code incorrect ou expiré. Vérifiez-le ou demandez-en un nouveau.",
    "rate limit": "Trop de demandes de code. Patientez quelques minutes avant de réessayer.",
    "For security purposes": "Patientez une minute avant de redemander un code.",
    "Signups not allowed": "Les inscriptions sont fermées pour le moment.",
    "Failed to fetch": "Pas de réseau ? Réessayez dans un instant." };
  for (const k in T) if (m.includes(k)) return T[k];
  return m;
};

// ───── carte d'un match (tableau du club, écran TV, page joueur) ─────
// opts : { titre, noms:[n0,n1], sous:[s0,s1], badge:true, pied:"", lien:"", classe:"" }
export function carteMatch(m, opts = {}) {
  const gm = gagnantMatch(m), f = m.format || "2sets_stb", sets = setsAffiches(m), live = m.statut === "en_cours";
  const enCours = sets.reduce((n, s, i) => (s[0] + s[1] > 0 ? i : n), 0);
  const srv = (k) => (m.service === k && live ? ' <span class="balle" title="Au service" role="img" aria-label="au service"></span>' : "");
  const noms = opts.noms || [m.camp0 || "—", m.camp1 || "—"];
  const ligne = (k) => `<tr><td class="nom"><span class="trait ${k ? "vis" : "club"}"></span>${esc(noms[k])}${srv(k)}${gm === k ? ' <span class="vainq">✓</span>' : ""}${opts.sous && opts.sous[k] ? `<small>${esc(opts.sous[k])}</small>` : ""}</td>${
    sets.map((s, i) => { const g = gagnantSet(s[0], s[1], i, f); return `<td class="j ${g === k || (g < 0 && live) ? "g" : ""}${live && i === enCours ? " cours" : ""}">${s[k]}</td>`; }).join("")}</tr>`;
  const tag = opts.lien ? `a href="${esc(opts.lien)}"` : "div";
  return `<${tag} class="carte ${opts.classe || ""}"><div class="tete"><b>${opts.titre ?? ""}</b>${opts.badge === false ? "" : `<span class="badge ${m.statut}">${STATUTS[m.statut]}</span>`}</div>
    <table class="score">${ligne(0)}${ligne(1)}</table>${opts.pied ? `<div class="maj">${opts.pied}</div>` : ""}</${opts.lien ? "a" : "div"}>`;
}

// ───── appels ─────
export async function rpc(nom, args) {
  const { data, error } = await sb.rpc(nom, args);
  if (error) throw error;
  return data;
}
export function compterVisite(club, page) {
  try {
    const k = "vu-" + club + "-" + page;
    if (sessionStorage.getItem(k)) return; sessionStorage.setItem(k, "1");
    sb.rpc("compter_visite_club", { p_slug: club, p_page: page }).then(() => {});
  } catch (e) {}
}
// Prévient les proches (notifications du navigateur) : la fonction serveur décide quoi envoyer
export async function notifier(matchId) {
  try {
    const { FONCTIONS_URL, SUPABASE_ANON: K } = await import("./config.js");
    await fetch(FONCTIONS_URL + "/notifier", { method: "POST", headers: { "Content-Type": "application/json", apikey: K, Authorization: "Bearer " + K }, body: JSON.stringify({ match: matchId }) });
  } catch (e) {}
}

// Paiement Stripe : la fonction serveur crée la page de paiement (ou le portail du club) et on y envoie le navigateur
export async function payer(action, cle) {
  const { FONCTIONS_URL, SUPABASE_ANON: K } = await import("./config.js");
  const r = await fetch(FONCTIONS_URL + "/paiement", { method: "POST", headers: { "Content-Type": "application/json", apikey: K, Authorization: "Bearer " + K }, body: JSON.stringify({ action, cle }) });
  const d = await r.json().catch(() => ({}));
  if (!r.ok || !d.url) throw new Error(d.erreur || "erreur du serveur de paiement");
  location.href = d.url;
}

// ───── mémoire locale (ce téléphone) ─────
export const local = {
  get(k, d) { try { const v = localStorage.getItem(k); return v == null ? d : JSON.parse(v); } catch (e) { return d; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) {} },
  del(k) { try { localStorage.removeItem(k); } catch (e) {} },
};
// Clé du compte joueur enregistrée sur ce téléphone
export const cleJoueur = () => local.get("smm-joueur", null);

export async function partager(titre, texte, url) {
  if (navigator.share) { try { await navigator.share({ title: titre, text: texte, url }); return "partage"; } catch (e) { if (e.name === "AbortError") return "annule"; } }
  try { await navigator.clipboard.writeText(texte + " " + url); return "copie"; } catch (e) { prompt("Copiez ce lien :", url); return "copie"; }
}
