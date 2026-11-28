/* Phase 13A team menus + coverages (presentation only — sim stays authoritative).
   Pure module, no DOM, no sim writes, no Math.random. Deterministic hash of
   the team abbr only, so every team (PFA or legacy test id) gets a stable
   identity. The playbook treats menus as SOFT weights (never a ban) and the
   adapter treats coverage as geometry (never outcomes). */

const COVERAGES = ["drop", "switch", "hedge", "ice"];

// Phase 13C: base defensive scheme identity (man | 2-3 zone | switching man).
// Orthogonal to PNR coverage above: scheme is WHO guards whom all possession,
// coverage is how the ball-screen itself is handled. Different hash salt so a
// team's scheme doesn't correlate with its coverage or offensive style.
const SCHEMES = ["man", "zone23", "switch"];

function hashAbbr(abbr) {
  const s = String(abbr || "???");
  let h = 0;
  for (let i = 0; i < s.length; i++) h = ((h * 31) + s.charCodeAt(i)) >>> 0;
  return h >>> 0;
}

// Six style archetypes. Each menu names 3 primaries + 2 counters drawn from
// the full family pool (old + new). Styles are flavor, not exclusivity.
const STYLES = [
  {
    name: "PNR",
    primaries: ["H_PNR", "SIDE_PNR", "SPAIN"],
    counters: ["SLIP", "POP"],
  },
  {
    name: "HORNS",
    primaries: ["HORNS", "HIGH_LOW", "FLOPPY"],
    counters: ["BACKDOOR", "POP"],
  },
  {
    name: "MOTION",
    primaries: ["SWING", "HANDOFF", "DELAY"],
    counters: ["BACKDOOR", "CUT45"],
  },
  {
    name: "POST",
    primaries: ["POST_ENTRY", "WEDGE", "SEAL"],
    counters: ["INSIDE_OUT", "CUT45"],
  },
  {
    name: "SHOOTERS",
    primaries: ["FLOPPY", "PINDOWN", "HAMMER"],
    counters: ["DRIFT", "CORNER_RELOC"],
  },
  {
    name: "BALANCED",
    primaries: ["H_PNR", "SWING", "POST_ENTRY"],
    counters: ["KICK", "EXTRA"],
  },
];

export function styleForTeam(teamAbbr) {
  const h = hashAbbr(teamAbbr);
  return STYLES[h % STYLES.length];
}

export function menuForTeam(teamAbbr) {
  const st = styleForTeam(teamAbbr);
  return { style: st.name, primaries: st.primaries.slice(), counters: st.counters.slice() };
}

// Soft menu weight: primaries pop, counters lift, everything else dips but
// never starves (history + coaching + event compatibility still apply).
export function menuWeight(fam, menu) {
  if (!menu) return 1;
  if ((menu.primaries || []).includes(fam)) return 1.9;
  if ((menu.counters || []).includes(fam)) return 1.4;
  return 0.75;
}

export function coverageForTeam(teamAbbr) {
  const h = hashAbbr(teamAbbr);
  return COVERAGES[h % COVERAGES.length];
}

export function schemeForTeam(teamAbbr) {
  const h = hashAbbr(String(teamAbbr || "???") + "|D");
  return SCHEMES[h % SCHEMES.length];
}

// Phase 15: HC owns the offensive gameplan too. Philosophy + tempo derive
// from the style identity (coherent, mostly league-average so most teams stay
// near the classic balance): POST grinds the paint slowly, SHOOTERS bombs
// away, MOTION pushes, everything else runs balanced/normal. The live
// S.coach[abbr].off/pace start here (seeded in createLive) and the CPU/user
// adjust from this base — never from a blank slate.
export function offPhilForTeam(teamAbbr) {
  const st = styleForTeam(teamAbbr).name;
  if (st === "POST") return "paint";
  if (st === "SHOOTERS") return "bombs";
  return "balanced";
}

export function paceForTeam(teamAbbr) {
  const st = styleForTeam(teamAbbr).name;
  if (st === "MOTION") return "fast";
  if (st === "POST") return "slow";
  return "normal";
}

// Resolve an offensive philosophy from any coach-shaped input: a bare phil
// string, a live state ({off}), an HC fragment ({offPhil}), or a full state
// ({hc:{offPhil}}). Unknown shapes fall back to league-average balanced.
export function offPhilOf(c) {
  if (!c) return "balanced";
  if (typeof c === "string") return c;
  if (typeof c.off === "string" && c.off) return c.off;
  if (typeof c.offPhil === "string" && c.offPhil) return c.offPhil;
  if (c.hc && typeof c.hc.offPhil === "string" && c.hc.offPhil) return c.hc.offPhil;
  return "balanced";
}
// Phase 14: Head Coach + Assistant Coach staff layer + exotic arcade drawer.
// HC owns gameplan identity (style/menu + coverage + scheme + in-game adj).
// AC owns the rotation-chain detail tag (presentation-first: stunt/tag/x-out).
// All hash-stable per team; adj starts null and is set only by the CPU staff
// updater from box-score + situation (deterministic, hysteresis-gated, zero
// new RNG draws). "Everything is in": the drawer holds six loud arcade looks
// the CPU rotates through situationally, capped by the updater (never every
// possession, never twice in a row without new info).
export const EXOTIC_ADJS = ["BLITZ", "DROP_DEEP", "TOP_LOCK", "SWITCH_ALL", "ZONE_131", "BOX_AND_1"];

const AC_TAGS = ["STUNT", "TAG", "XOUT", "SHRINK"];

export function acForTeam(teamAbbr) {
  const h = hashAbbr(String(teamAbbr || "???") + "|AC");
  return AC_TAGS[h % AC_TAGS.length];
}

export function staffForTeam(teamAbbr) {
  const m = menuForTeam(teamAbbr);
  return {
    team: String(teamAbbr),
    style: m.style,
    menu: m,
    offPhil: offPhilForTeam(teamAbbr),
    pace: paceForTeam(teamAbbr),
    coverage: coverageForTeam(teamAbbr),
    scheme: schemeForTeam(teamAbbr),
    ac: acForTeam(teamAbbr),
    adj: null,
  };
}

// Pure exotic picker (no RNG, no sim writes). evCount drives a slow rotation
// so every look appears arcade-style across a game; matchup overrides snap to
// the situational answer when the box score demands it.
export function pickExoticAdj(o) {
  o = o || {};
  const ev = o.evCount | 0;
  const threeRate = +o.threeRate || 0;
  const bigRate = +o.bigRate || 0;
  const hasStar = !!o.hasStar;
  const clutch = !!o.clutch;
  const trailing = !!o.trailing;
  if (hasStar && (ev % 12) < 4) return "BOX_AND_1";
  if (threeRate > 0.38) return "TOP_LOCK";
  if (bigRate > 0.45) return "DROP_DEEP";
  if (clutch) return trailing ? "BLITZ" : "DROP_DEEP";
  return EXOTIC_ADJS[Math.floor(ev / 10) % EXOTIC_ADJS.length];
}

export function debugMenu(teamAbbr) {
  const m = menuForTeam(teamAbbr);
  return { team: String(teamAbbr), ...m, offPhil: offPhilForTeam(teamAbbr), pace: paceForTeam(teamAbbr), coverage: coverageForTeam(teamAbbr), scheme: schemeForTeam(teamAbbr), ac: acForTeam(teamAbbr), exotics: EXOTIC_ADJS.slice() };
}
