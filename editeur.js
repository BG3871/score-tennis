// Éditeur de score commun : page du court (QR code), saisie déléguée et espace joueur.
// Le score est enregistré dans le match ; le tableau du club et la page du joueur se mettent à jour seuls.
import { sb, esc, nbSets, FORMATS, STATUTS, notifier, erreurLisible } from "./common.js?v=6";

// el : conteneur · m : match · cle : clé qui donne le droit de saisir
// opts : { titres:[t0,t1] (noms des équipes), editerNoms:true, surFin(m) }
export function monterEditeur(el, m, cle, opts = {}) {
  let envoiTimer = null, enCours = false, aRenvoyer = false, modifLocale = 0, srvTimer = null;
  const n = nbSets(m.format);
  while (m.sets.length < n) m.sets.push([0, 0]);
  const titres = opts.titres || ["Camp 1", "Camp 2"];

  function dessiner() {
    const fini = m.statut === "termine", stop = m.statut === "interrompu";
    el.innerHTML = `
    <div class="statut ok" id="ed-st">Score enregistré ✓</div>
    <div class="carte">
      <div class="service"><span class="n">Service</span>
        <button class="srv club ${m.service === 0 ? "on" : ""}" data-srv="0"><span class="balle" aria-hidden="true"></span>${esc(m.camp0 || titres[0])}</button>
        <button class="srv vis ${m.service === 1 ? "on" : ""}" data-srv="1"><span class="balle" aria-hidden="true"></span>${esc(m.camp1 || titres[1])}</button></div>
      <div class="entetes"><span class="n"></span><span style="color:var(--club)">${esc(m.camp0 || titres[0])}</span><span style="color:var(--terre-fonce)">${esc(m.camp1 || titres[1])}</span></div>
      ${m.sets.slice(0, n).map((s, i) => `<div class="set"><span class="n">${i === 2 && m.format === "2sets_stb" ? "Super<br><small>tie-break</small>" : "Set " + (i + 1)}</span>
        <div class="cpt club"><button data-s="${i}" data-k="0" data-d="-1" aria-label="moins">−</button><span>${s[0]}</span><button data-s="${i}" data-k="0" data-d="1" aria-label="plus">+</button></div>
        <div class="cpt vis"><button data-s="${i}" data-k="1" data-d="-1" aria-label="moins">−</button><span>${s[1]}</span><button data-s="${i}" data-k="1" data-d="1" aria-label="plus">+</button></div></div>`).join("")}
      <p class="aide">${esc(FORMATS[m.format] || "")} · on compte les jeux, pas les points</p>
    </div>
    ${opts.editerNoms === false ? "" : `<div class="carte">
      <label class="l">${esc(titres[0])} : joueur(s)</label><input class="t" id="ed-c0" value="${esc(m.camp0)}" placeholder="ex. Martin / Durand">
      <label class="l">${esc(titres[1])} : joueur(s)</label><input class="t" id="ed-c1" value="${esc(m.camp1)}" placeholder="ex. Petit">
    </div>`}
    <div class="duo">
      <button class="btn sec" id="ed-pause">${stop ? "▶ Reprendre le match" : "⏸ Interrompu (pluie, retard)"}</button>
      <button class="btn ${fini ? "sec" : ""}" id="ed-fin">${fini ? "Rouvrir le match" : "✓ Match terminé"}</button>
    </div>`;
    el.querySelectorAll(".cpt button").forEach((b) => b.addEventListener("click", () => {
      const s = +b.dataset.s, k = +b.dataset.k, max = s === 2 && m.format === "2sets_stb" ? 30 : 7;
      m.sets[s][k] = Math.min(max, Math.max(0, m.sets[s][k] + +b.dataset.d));
      b.parentElement.querySelector("span").textContent = m.sets[s][k];
      if (m.statut === "attente" || m.statut === "interrompu") { m.statut = "en_cours"; }
      // le service change à chaque jeu : on l'alterne automatiquement (corrigeable d'un tap)
      if (+b.dataset.d > 0 && (m.service === 0 || m.service === 1)) { m.service = 1 - m.service; marquerService(); }
      planifier();
    }));
    ["ed-c0", "ed-c1"].forEach((id, k) => { const i = document.getElementById(id); if (i) i.addEventListener("input", (e) => { m["camp" + k] = e.target.value; planifier(800); }); });
    el.querySelectorAll(".srv").forEach((b) => b.addEventListener("click", () => { const v = +b.dataset.srv; m.service = m.service === v ? null : v; marquerService(); planifier(); }));
    document.getElementById("ed-fin").addEventListener("click", () => {
      m.statut = m.statut === "termine" ? "en_cours" : "termine"; planifier(0); dessiner(); etat("att", "Enregistrement…");
      if (m.statut === "termine" && opts.surFin) opts.surFin(m);
    });
    document.getElementById("ed-pause").addEventListener("click", () => { m.statut = m.statut === "interrompu" ? "en_cours" : "interrompu"; planifier(0); dessiner(); etat("att", "Enregistrement…"); });
  }
  function marquerService() { el.querySelectorAll(".srv").forEach((b) => b.classList.toggle("on", +b.dataset.srv === m.service)); }
  function etat(cls, t) { const e = document.getElementById("ed-st"); if (e) { e.className = "statut " + cls; e.textContent = t; } }
  function planifier(delai = 350) {
    modifLocale = Date.now(); etat("att", "Enregistrement…");
    clearTimeout(envoiTimer); envoiTimer = setTimeout(() => { envoiTimer = null; envoyer(); }, delai);
  }
  async function envoyer() {
    if (enCours) { aRenvoyer = true; return; }
    enCours = true;
    const { data, error } = await sb.rpc("maj_match", { p_match: m.id, p_cle: cle, p_sets: m.sets, p_camp0: m.camp0, p_camp1: m.camp1, p_statut: m.statut, p_service: m.service ?? -1 });
    enCours = false;
    if (aRenvoyer) { aRenvoyer = false; return envoyer(); }
    if (error) {
      if (/cle invalide/.test(error.message)) etat("err", erreurLisible(error));
      else { etat("err", "Pas envoyé (réseau). Nouvel essai…"); setTimeout(envoyer, 3000); }
    } else {
      if (!envoiTimer) etat("ok", "Score enregistré ✓");
      if (data) notifier(m.id);   // début, fin de set, interruption ou fin : on prévient les proches
    }
  }
  window.addEventListener("online", () => envoyer());
  // Quelqu'un d'autre saisit sur le même match : on se met à jour si on n'est pas en train d'écrire
  const canal = sb.channel("ed-" + m.id).on("postgres_changes", { event: "UPDATE", schema: "public", table: "matchs", filter: "id=eq." + m.id }, (p) => {
    if (!enCours && !envoiTimer && Date.now() - modifLocale > 3000) { Object.assign(m, p.new); while (m.sets.length < n) m.sets.push([0, 0]); dessiner(); }
  }).subscribe();
  dessiner();
  return { stop() { sb.removeChannel(canal); }, match: m };
}
