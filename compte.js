// Comptes Suis mon match : connexion par code à usage unique reçu par e-mail (pas de mot de passe).
import { sb, esc, erreurLisible } from "./common.js?v=6";

export async function session() {
  try { const { data } = await sb.auth.getSession(); return data.session; } catch (e) { return null; }
}
export async function deconnexion() { try { await sb.auth.signOut(); } catch (e) {} }

// Formulaire en deux temps : adresse e-mail, puis code reçu. onOk() est appelé une fois connecté.
// Le lien contenu dans l'e-mail fonctionne aussi (il revient sur la même page).
export function formConnexion(el, { intro = "", bouton = "Recevoir un code", onOk }) {
  let email = "", fait = false;
  const fini = async () => { if (fait) return; fait = true; sub && sub.unsubscribe(); onOk && (await onOk()); };
  const { data } = sb.auth.onAuthStateChange((evt) => { if (evt === "SIGNED_IN") setTimeout(fini, 0); });
  const sub = data && data.subscription;
  const etape1 = (msg) => {
    el.innerHTML = `${intro ? `<p class="aide">${intro}</p>` : ""}
      <label class="l">Votre adresse e-mail</label>
      <input class="t" id="cx-mail" type="email" autocomplete="email" inputmode="email" placeholder="prenom@exemple.fr" value="${esc(email)}">
      <button class="btn" id="cx-envoi">${esc(bouton)}</button>
      <p class="aide">Pas de mot de passe : nous vous envoyons un code à usage unique.</p><p class="msg" id="cx-msg">${esc(msg || "")}</p>`;
    const go = async () => {
      email = el.querySelector("#cx-mail").value.trim().toLowerCase();
      if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return (el.querySelector("#cx-msg").textContent = "Adresse e-mail invalide.");
      el.querySelector("#cx-envoi").disabled = true;
      const { error } = await sb.auth.signInWithOtp({ email, options: { shouldCreateUser: true, emailRedirectTo: location.href.split("#")[0] } });
      if (error) return etape1(erreurLisible(error));
      etape2();
    };
    el.querySelector("#cx-envoi").onclick = go;
    el.querySelector("#cx-mail").onkeydown = (e) => e.key === "Enter" && go();
  };
  const etape2 = (msg) => {
    el.innerHTML = `<p>Code envoyé à <b>${esc(email)}</b>. Il arrive en général en moins d'une minute (pensez à regarder les indésirables).</p>
      <label class="l">Code reçu</label>
      <input class="t code" id="cx-code" inputmode="numeric" autocomplete="one-time-code" maxlength="10" placeholder="123456">
      <button class="btn" id="cx-ok">Se connecter</button>
      <p class="aide"><button class="lien" id="cx-autre">Changer d'adresse ou renvoyer un code</button></p><p class="msg" id="cx-msg">${esc(msg || "")}</p>`;
    const ok = async () => {
      const token = el.querySelector("#cx-code").value.replace(/\D/g, "");
      if (token.length < 6) return (el.querySelector("#cx-msg").textContent = "Le code contient au moins 6 chiffres.");
      el.querySelector("#cx-ok").disabled = true;
      const { error } = await sb.auth.verifyOtp({ email, token, type: "email" });
      if (error) return etape2(erreurLisible(error));
      // onAuthStateChange appelle fini()
    };
    el.querySelector("#cx-ok").onclick = ok;
    el.querySelector("#cx-code").onkeydown = (e) => e.key === "Enter" && ok();
    el.querySelector("#cx-autre").onclick = () => etape1();
    el.querySelector("#cx-code").focus();
  };
  etape1();
}
