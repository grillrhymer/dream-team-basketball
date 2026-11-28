/* Phase 10.5 dev-only test helper (NOT wired into UI).
   Run via page_eval: (await import("./src/stage-test.js")).runStageAudit()
   Checks the CURRENTLY visible screen only — drive navigation in the eval. */
const CRITICAL = [
  "#playBtn", "#drawBtn", "#lockBtn", "#rosterBtn", "#autoBtn", "#clearBtn",
  "#poConfirm", "#snConfirm", "#poSkip", "#snSkip", "#poAdvance", "#snAdvance",
  "#snSimEnd", "#snWatch", "#poBackBtn", "#poQContinue", "#poGameSkip",
  "#poGameBack", "#poTimeoutBtn", "#poTOResume",
  "#snTmClose", "#snGameClose", "#snPlClose", "#snChampQuit", "#snAgain",
  "#poTmClose", "#poChampQuit", "#poAgain", "#howClose", "#rosterBackBtn",
];
const SCROLLERS = [
  ".tablewrap", ".pool", ".po-log", ".po-feed", "#rosterList", "#rosterSide",
  ".sn-tablewrap", ".sn-daylog", "#poBoxA", "#poBoxB", ".po-bracket",
  ".po-team-grid", ".modal", ".reveal", ".stage", ".spotlight", "#povGame",
];

function visible(el) {
  if (!el || el.hidden) return false;
  const cs = getComputedStyle(el);
  return cs.display !== "none" && cs.visibility !== "hidden";
}

// Reachable via an ancestor scroll region that itself intersects the bounds
// (e.g. the watch screen scrolls inside the surface; roster detail scrolls
// inside its panel). Unscrollable clipping is the failure, not off-position.
function scrollReachable(el, bounds) {
  let a = el.parentElement;
  while (a && a !== document.body) {
    const cs = getComputedStyle(a);
    if ((cs.overflowY === "auto" || cs.overflowY === "scroll") && a.clientHeight > 0) {
      const r = a.getBoundingClientRect();
      if (r.right > bounds.l && r.left < bounds.r && r.bottom > bounds.t && r.top < bounds.b) return true;
    }
    a = a.parentElement;
  }
  return false;
}

export function runStageAudit() {
  const st = window.__stage ? window.__stage() : null;
  const surf = document.getElementById("surface").getBoundingClientRect();
  const vw = window.innerWidth, vh = window.innerHeight;
  const bounds = st && st.mode === "desktop"
    ? { l: surf.left, t: surf.top, r: surf.right, b: surf.bottom }
    // mobile + scroll-fallback: the page itself scrolls, so anything inside
    // the full document is reachable; only overflow-hidden clipping can trap.
    : { l: 0, t: 0, r: Math.max(vw, document.documentElement.scrollWidth),
        b: Math.max(vh, document.documentElement.scrollHeight) };
  const fails = [];
  const checked = [];
  for (const sel of CRITICAL) {
    const el = document.querySelector(sel);
    if (!el || !visible(el)) continue;
    if (el.closest("[hidden]")) continue; // inside a hidden screen: not applicable
    // fixed overlays (modals) are reachable by design if their backdrop shows
    const b = el.getBoundingClientRect();
    if (b.width < 2 && b.height < 2) continue; // hidden via other means: not applicable
    checked.push(sel);
    const inside = b.left >= bounds.l - 1 && b.top >= bounds.t - 1 &&
      b.right <= bounds.r + 1 && b.bottom <= bounds.b + 1;
    if (!inside && !scrollReachable(el, bounds)) {
      fails.push(`${sel}: rect [${Math.round(b.left)},${Math.round(b.top)},${Math.round(b.right)},${Math.round(b.bottom)}] outside [${Math.round(bounds.l)},${Math.round(bounds.t)},${Math.round(bounds.r)},${Math.round(bounds.b)}]`);
    }
  }
  for (const sel of ["#menuOverlay", ".modal-back", ".po-takeover", ".reveal"]) {
    for (const el of document.querySelectorAll(sel)) {
      if (!visible(el) || el.closest("[hidden]")) continue;
      const b = el.getBoundingClientRect();
      if (b.width < 2) { fails.push(`${sel}: zero size`); continue; }
      if (b.left > vw - 2 || b.top > vh - 2) fails.push(`${sel}: backdrop off-viewport`);
    }
  }
  // scrollability: overflowing content must live in a real scroll region
  const scrollFails = [];
  for (const sel of SCROLLERS) {
    for (const el of document.querySelectorAll(sel)) {
      if (!visible(el)) continue;
      const over = el.scrollHeight - el.clientHeight;
      if (over > 2) {
        const oy = getComputedStyle(el).overflowY;
        if (oy !== "auto" && oy !== "scroll") {
          scrollFails.push(`${sel}: ${over}px clipped but overflow-y:${oy}`);
        }
      }
    }
  }
  return { mode: st && st.mode, scale: st && st.scale, checked, fails, scrollFails,
    overflowX: st && st.overflowX, overflowY: st && st.overflowY };
}
