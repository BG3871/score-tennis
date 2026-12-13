// Suis mon match : ouvre la page de paiement Stripe (Pass joueur, abonnement club) ou le portail d'abonnement du club.
// Le navigateur envoie { action: "pass" | "club" | "portail", cle } et reçoit { url } vers laquelle il est redirigé.
// La clé (joueur ou organisateur) est vérifiée en base ; l'opération est enregistrée avant l'appel à Stripe
// et son identifiant sert de clé d'idempotence.
import Stripe from "npm:stripe@18.5.0";
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const SITE = "https://suismonmatch.com/";
const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY") ?? "", { httpClient: Stripe.createFetchHttpClient() });
const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
// Nom et couleurs du site sur la page de paiement Stripe (le nom légal reste sur reçus et factures).
const MARQUE = { display_name: "Suis mon match", button_color: "#C1502E", background_color: "#FBF7F1", border_style: "rounded", font_family: "inter" } as const;
const PIED = "Bruno George, EI · SIRET 131 660 722 00011 · TVA non applicable, art. 293 B du CGI";

async function rpc(nom: string, args: Record<string, unknown>) {
  const { data, error } = await sb.rpc(nom, args);
  if (error) throw new Error(error.message);
  return data;
}
const repondre = (corps: unknown, status = 200) => Response.json(corps, { status, headers: CORS });

// Session déjà créée pour ce paiement et encore ouverte : on la réutilise (double clic, retour arrière)
async function sessionOuverte(id: string | null) {
  if (!id) return null;
  try { const s = await stripe.checkout.sessions.retrieve(id); return s.status === "open" ? s : null; } catch { return null; }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const { action, cle } = await req.json();
    if (typeof cle !== "string" || cle.length > 100) return repondre({ erreur: "cle invalide" }, 400);

    if (action === "pass") {
      const P = await rpc("stripe_preparer", { p_type: "pass", p_cle: cle });
      const deja = await sessionOuverte(P.session);
      if (deja) return repondre({ url: deja.url });
      const s = await stripe.checkout.sessions.create({
        mode: "payment",
        line_items: [{ price: P.prix, quantity: 1 }],
        client_reference_id: P.paiement,
        metadata: { smm: "pass", paiement: P.paiement, joueur: P.pseudo },
        payment_intent_data: { metadata: { smm: "pass", paiement: P.paiement }, description: "Pass joueur Suis mon match (12 mois)" },
        ...(P.email ? { customer_email: P.email } : {}),
        invoice_creation: { enabled: true, invoice_data: { description: `Pass joueur pour ${P.nom} (suismonmatch.com/j.html?p=${P.pseudo}), valable 12 mois, sans renouvellement automatique.`, footer: PIED, metadata: { smm: "pass", paiement: P.paiement } } },
        locale: "fr",
        branding_settings: MARQUE,
        success_url: SITE + "joueur.html?pass=merci",
        cancel_url: SITE + "joueur.html",
      }, { idempotencyKey: "pass-" + P.paiement });
      await rpc("stripe_session", { p_paiement: P.paiement, p_session: s.id });
      return repondre({ url: s.url });
    }

    if (action === "club") {
      const P = await rpc("stripe_preparer", { p_type: "club", p_cle: cle });
      const deja = await sessionOuverte(P.session);
      if (deja) return repondre({ url: deja.url });
      const retour = SITE + "admin.html?club=" + encodeURIComponent(P.slug);
      const s = await stripe.checkout.sessions.create({
        mode: "subscription",
        line_items: [{ price: P.prix, quantity: 1 }],
        client_reference_id: P.paiement,
        metadata: { smm: "club", paiement: P.paiement, club: P.club },
        subscription_data: { metadata: { smm: "club", club: P.club, slug: P.slug }, description: `Abonnement Suis mon match · ${P.nom}` },
        ...(P.customer ? { customer: P.customer } : {}),
        billing_address_collection: "required",
        locale: "fr",
        branding_settings: MARQUE,
        success_url: retour + "&abonnement=merci",
        cancel_url: retour,
      }, { idempotencyKey: "club-" + P.paiement });
      await rpc("stripe_session", { p_paiement: P.paiement, p_session: s.id });
      return repondre({ url: s.url });
    }

    if (action === "portail") {
      const client = await rpc("stripe_client_club", { p_cle: cle });
      if (!client) return repondre({ erreur: "aucun abonnement" }, 404);
      const cfg = await rpc("stripe_config", {});
      const s = await stripe.billingPortal.sessions.create({ customer: client, configuration: cfg.portail || undefined, return_url: SITE + "admin.html", locale: "fr" });
      return repondre({ url: s.url });
    }
    return repondre({ erreur: "action inconnue" }, 400);
  } catch (e) {
    const m = (e as Error).message || String(e);
    const connu = /cle invalide|cle organisateur invalide|vente fermee|club deja abonne/.exec(m);
    console.error("paiement", m);
    return repondre({ erreur: connu ? connu[0] : "erreur du serveur de paiement" }, connu ? 400 : 500);
  }
});
