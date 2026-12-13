// Suis mon match : reçoit les événements Stripe et met la base à jour (Pass payé, état de l'abonnement des clubs).
// Chaque événement est vérifié (signature), puis l'objet est relu chez Stripe : on enregistre son état actuel,
// jamais le contenu de l'événement, pour qu'un événement en double ou en retard ne laisse pas un état périmé.
// Les mises à jour en base sont idempotentes. En cas d'erreur on répond 500 : Stripe renverra l'événement.
import Stripe from "npm:stripe@18.5.0";
import { createClient } from "npm:@supabase/supabase-js@2";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY") ?? "", { httpClient: Stripe.createFetchHttpClient() });
const crypto = Stripe.createSubtleCryptoProvider();
const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

async function rpc(nom: string, args: Record<string, unknown>) {
  const { data, error } = await sb.rpc(nom, args);
  if (error) throw new Error(nom + " : " + error.message);
  return data;
}

async function majClub(subId: string, paiement: string | null) {
  const sub = await stripe.subscriptions.retrieve(subId);
  if (sub.metadata?.smm !== "club" || !sub.metadata.club) return;
  // selon la version de l'API, la fin de période est sur l'abonnement ou sur sa ligne
  const fin = (sub.items?.data?.[0] as unknown as { current_period_end?: number })?.current_period_end
    ?? (sub as unknown as { current_period_end?: number }).current_period_end;
  await rpc("stripe_club_maj", {
    p_club: sub.metadata.club, p_paiement: paiement,
    p_customer: typeof sub.customer === "string" ? sub.customer : sub.customer.id,
    p_subscription: sub.id, p_statut: sub.status,
    p_fin: fin ? new Date(fin * 1000).toISOString() : null, p_annule: !!sub.cancel_at_period_end,
  });
}

function abonnementDeFacture(inv: Record<string, any>): string | null {
  const s = inv.parent?.subscription_details?.subscription ?? inv.subscription;
  return !s ? null : typeof s === "string" ? s : s.id;
}

Deno.serve(async (req) => {
  const sig = req.headers.get("stripe-signature");
  const corps = await req.text();
  let evt: Stripe.Event;
  try {
    evt = await stripe.webhooks.constructEventAsync(corps, sig ?? "", Deno.env.get("STRIPE_WEBHOOK_SECRET") ?? "", undefined, crypto);
  } catch (e) {
    return new Response("signature invalide", { status: 400 });
  }
  try {
    const o = evt.data.object as Record<string, any>;
    switch (evt.type) {
      case "checkout.session.completed":
      case "checkout.session.async_payment_succeeded": {
        const s = await stripe.checkout.sessions.retrieve(o.id);
        if (s.metadata?.smm === "pass" && s.payment_status === "paid") {
          await rpc("stripe_pass_paye", { p_paiement: s.client_reference_id, p_session: s.id, p_montant: s.amount_total });
        } else if (s.metadata?.smm === "club" && s.subscription) {
          await majClub(typeof s.subscription === "string" ? s.subscription : s.subscription.id, s.client_reference_id);
        }
        break;
      }
      case "invoice.paid":
      case "invoice.payment_failed": {
        const id = abonnementDeFacture(o);
        if (id) await majClub(id, null);
        break;
      }
      case "customer.subscription.created":
      case "customer.subscription.updated":
      case "customer.subscription.deleted":
        await majClub(o.id, null);
        break;
    }
    return Response.json({ recu: true });
  } catch (e) {
    console.error("webhook", evt.type, evt.id, (e as Error).message);
    return new Response("erreur", { status: 500 });
  }
});
