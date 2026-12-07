// Suis mon match : prévient les proches d'un joueur (notifications du navigateur).
// Appelée par la page de saisie quand un événement se produit (début, fin de set, interruption, fin).
// L'événement est « pris » une seule fois en base : appeler plusieurs fois n'envoie rien de plus.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
let pret: Promise<string> | null = null;

// Clés VAPID et adresse du site, gardées dans une table privée (lisible seulement côté serveur)
function config(): Promise<string> {
  pret ??= (async () => {
    const { data, error } = await sb.from("config_serveur").select("nom, valeur");
    if (error) throw error;
    const c = Object.fromEntries(data.map((x: { nom: string; valeur: string }) => [x.nom, x.valeur]));
    webpush.setVapidDetails(c.site_url, c.vapid_public, c.vapid_prive);
    return c.site_url as string;
  })();
  return pret;
}

type Sets = number[][];
function score(sets: Sets, camp: number) {
  return sets.filter((s) => s[0] + s[1] > 0).map((s) => `${s[camp]}-${s[1 - camp]}`).join(" ");
}
function gagnant(sets: Sets, format: string) {
  const r = [0, 0];
  sets.forEach(([a, b], i) => {
    const stb = i === 2 && format === "2sets_stb";
    const g = stb ? (Math.max(a, b) >= 10 && Math.abs(a - b) >= 2 ? (a > b ? 0 : 1) : -1)
      : (a >= 6 && a - b >= 2) || (a === 7 && b <= 6) ? 0 : (b >= 6 && b - a >= 2) || (b === 7 && a <= 6) ? 1 : -1;
    if (g >= 0) r[g]++;
  });
  return r[0] > r[1] ? 0 : r[1] > r[0] ? 1 : -1;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const { match } = await req.json();
    if (typeof match !== "string" || !/^[0-9a-f-]{36}$/.test(match)) return new Response("match invalide", { status: 400, headers: CORS });
    const site = await config();
    const { data: E, error } = await sb.rpc("prendre_evenement", { p_match: match });
    if (error) throw error;
    if (!E) return Response.json({ envoye: 0 }, { headers: CORS });
    let envoye = 0;
    for (const j of E.joueurs) {
      if (!j.abos.length) continue;
      const adv = j.camp === 0 ? E.camp1 : E.camp0, sc = score(E.sets, j.camp);
      const ou = E.terrain ? `${E.terrain.club} · court ${E.terrain.num}` : E.lieu || "";
      let title = "", body = "";
      if (E.evt === "debut") { title = `🎾 ${j.nom} commence son match`; body = [adv ? "contre " + adv : "", ou].filter(Boolean).join(" · "); }
      else if (E.evt === "fin") {
        const g = gagnant(E.sets, E.format);
        title = g < 0 ? `Match de ${j.nom} terminé` : g === j.camp ? `🏆 ${j.nom} a gagné !` : `${j.nom} a perdu`;
        body = `${sc}${adv ? " contre " + adv : ""}`;
      } else if (E.evt === "interrompu") { title = `⏸ Match de ${j.nom} interrompu`; body = sc; }
      else { title = `${j.nom} : fin du set ${E.evt.slice(3)}`; body = `${sc}${adv ? " contre " + adv : ""}`; }
      const url = `${site}j.html?p=${encodeURIComponent(j.pseudo)}${j.vue ? "&v=" + encodeURIComponent(j.vue) : ""}`;
      const charge = JSON.stringify({ title, body, url, tag: "match-" + match });
      await Promise.all(j.abos.map(async (a: { id: string; endpoint: string; p256dh: string; auth: string }) => {
        try {
          await webpush.sendNotification({ endpoint: a.endpoint, keys: { p256dh: a.p256dh, auth: a.auth } }, charge, { TTL: 3600, urgency: "high" });
          envoye++;
          await sb.rpc("push_ok", { p_id: a.id });
        } catch (e) {
          const code = (e as { statusCode?: number }).statusCode;
          await sb.rpc("push_echec", { p_id: a.id, p_definitif: code === 404 || code === 410 });
        }
      }));
    }
    return Response.json({ evt: E.evt, envoye }, { headers: CORS });
  } catch (e) {
    return Response.json({ erreur: String((e as Error).message || e) }, { status: 500, headers: CORS });
  }
});
