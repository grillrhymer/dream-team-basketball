/* Phase 12 choreography (presentation only — the sim stays authoritative).
   Pure functions: zone/coach/archetype → visual targets. No DOM, no sim
   writes, no Math.random (deterministic hash only — seeded tests must stay
   green). Timing-independent inputs only: pids, slots, prep'd attrs, seq,
   coach state. NEVER live rendered positions (those vary with frame timing
   and would make tests flaky).
   Coordinate convention: canonical attack-left, mirrored by callers. */

import { zonePos, SLOT_ZONES, inboundSpot } from "./zones.js";
import { attackRim, defenderSpot } from "./court-viz.js";
import { offPhilOf } from "./team-menus.js";

// Deterministic [0,1) hash of an integer (choreography variety without RNG).
export function h01(n) {
  let x = (n >>> 0) || 1;
  x = (x * 2654435761) >>> 0;
  x ^= x >>> 15;
  x = (x * 2246822519) >>> 0;
  x ^= x >>> 13;
  return (x >>> 0) / 4294967296;
}

const num = (v, fb) => (typeof v === "number" && isFinite(v) ? v : fb);

// ---- archetypes (12G): tendencies from prep'd attrs + slot, never names ----
export function archOf(p) {
  const slot = p.slot || "SF";
  const big = slot === "C" || slot === "PF";
  const guard = slot === "PG" || slot === "SG";
  const three = num(p.three, 70), dunk = num(p.dunk, 60), close = num(p.close, 70);
  const layup = num(p.layup, 70), hdl = num(p.hdl, 70), pass = num(p.pass, 70);
  const oreb = num(p.oreb, 62), dreb = num(p.dreb, 68);
  const stl = num(p.stl, 68), blk = num(p.blk, 60);
  const perimD = num(p.perimD, 70), usage = num(p.usage, 0.7);
  const rim = 0.5 * dunk + 0.3 * close + 0.2 * oreb;
  const space = three;
  const handle = 0.4 * hdl + 0.4 * pass + usage * 10;
  const glass = 0.5 * oreb + 0.5 * dreb;
  const tags = [];
  let primary = "WING";
  if (big && rim > space + 12) primary = "RIM";
  else if (big && three >= 70) primary = "STRETCH";
  else if (guard && handle >= 70 && usage >= 0.55) primary = "CREATOR";
  else if (space >= 78 && !(big && rim > space)) primary = "SHOOTER";
  else if (!big && layup >= 76) primary = "SLASHER";
  if (glass >= 80) tags.push("GLASS");
  if (blk >= 80) tags.push("RIMPROT");
  if (guard && perimD >= 82) tags.push("LOCK");
  if (stl >= 80) tags.push("HAWK");
  if (primary === "RIM" && space >= 70) tags.push("STRETCH");
  if (primary === "CREATOR" && space >= 78) tags.push("SHOOTER");
  return { primary, tags, rim, space, handle, glass, big, guard };
}

// ---- team role plan (12D/12E): ids only, slot-priority + handle, fallback-safe ----
export function planRoles(five, featId) {
  const ps = (five || []).slice();
  if (!ps.length) return { inbId: null, outletId: null, rimId: null, trailId: null };
  const bySlot = {};
  for (const p of ps) (bySlot[p.slot] = bySlot[p.slot] || []).push(p);
  const arch = {};
  for (const p of ps) arch[p.id] = archOf(p);
  const handleOf = (p) => arch[p.id].handle;
  // Inbounder: suitable non-primary-handler — big slots first, lowest handle.
  const order = ["C", "PF", "SF", "SG", "PG"];
  let inb = null;
  for (const s of order) {
    const c = (bySlot[s] || []).slice().sort((a, b) => handleOf(a) - handleOf(b) || (a.id < b.id ? -1 : 1));
    if (c.length) { inb = c[0]; break; }
  }
  inb = inb || ps.slice().sort((a, b) => handleOf(a) - handleOf(b) || (a.id < b.id ? -1 : 1))[0];
  // Outlet/receiver: featured when suitable, else highest handle, never inbounder.
  // Ties break by slot priority (guards first) then id — deterministic.
  const SLOT_PRI = { PG: 0, SG: 1, SF: 2, PF: 3, C: 4 };
  const feat = featId ? ps.find((p) => p.id === featId) : null;
  const featOk = feat && feat.id !== inb.id && (arch[feat.id].guard || feat.slot === "SF");
  let outlet = featOk ? feat : null;
  if (!outlet) {
    const c = ps.filter((p) => p.id !== inb.id).sort((a, b) =>
      handleOf(b) - handleOf(a) || (SLOT_PRI[a.slot] ?? 9) - (SLOT_PRI[b.slot] ?? 9) || (a.id < b.id ? -1 : 1));
    outlet = c[0] || inb;
  }
  // Rim runner: highest rim tilt. Trailer: stretchiest big, else most space.
  const rimId = ps.slice().sort((a, b) => arch[b.id].rim - arch[a.id].rim || (a.id < b.id ? -1 : 1))[0].id;
  const bigs = ps.filter((p) => arch[p.id].big);
  const trailPool = bigs.length ? bigs : ps;
  const trailId = trailPool.slice().sort((a, b) => arch[b.id].space - arch[a.id].space || (a.id < b.id ? -1 : 1))[0].id;
  return { inbId: inb.id, outletId: outlet.id, rimId, trailId, arch };
}

// ---- half-court spots, coaching-shaped (12H/12F) ----
function pushOut(spot, rim, k) {
  let dx = spot.x - rim.x, dy = (spot.y - rim.y) * (1280 / 691);
  const L = Math.hypot(dx, dy) || 1;
  return { x: spot.x + (dx / L) * k, y: spot.y + ((dy / L) * k) / (1280 / 691) };
}
const lerpP = (a, b, t) => ({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });

const BOMB_SET = { PG: "TOP", SG: "RIGHT_CORNER", SF: "LEFT_CORNER", PF: "RIGHT_SLOT", C: "HIGH_POST" };
const PAINT_SET = { PG: "TOP", SG: "RIGHT_SLOT", SF: "LEFT_SLOT", PF: "LEFT_LOW_POST", C: "RIGHT_LOW_POST" };

export function offSpotFor(p, arch, offCoach, featId, attackLeft) {
  offCoach = offPhilOf(offCoach); // Phase 15: accepts phil string or any coach/HC shape
  const slot = p.slot || "SF";
  const rim = attackRim(attackLeft);
  let spot;
  if (offCoach === "bombs") {
    spot = zonePos(BOMB_SET[slot] || SLOT_ZONES[slot], attackLeft);
    if (!arch.big) spot = pushOut(spot, rim, 0.035); // measurably deeper spacing
  } else if (offCoach === "paint") {
    spot = zonePos(PAINT_SET[slot] || SLOT_ZONES[slot], attackLeft);
  } else {
    let zn = SLOT_ZONES[slot] || "TOP";
    if (arch.big) zn = arch.primary === "RIM" ? (slot === "C" ? "RIGHT_LOW_POST" : "LEFT_LOW_POST") : "HIGH_POST";
    else if (arch.primary === "SHOOTER") zn = slot === "SG" ? "RIGHT_CORNER" : slot === "SF" ? "LEFT_CORNER" : zn;
    spot = zonePos(zn, attackLeft);
  }
  // Featured hub: featured guard/wing seeks a central receiving spot.
  if (featId && p.id === featId && (arch.guard || slot === "SF")) {
    spot = zonePos(slot === "PG" ? "TOP" : slot === "SG" ? "RIGHT_SLOT" : "LEFT_SLOT", attackLeft);
  }
  return spot;
}

export function defSpotFor(p, idx, anchorSpot, rim, defCoach, focusSpot, scheme, adj) {
  const lateral = (idx % 2 === 0 ? 1 : -1) * 0.014;
  let spot = defenderSpot(anchorSpot, rim, lateral);
  if (defCoach === "prop") {
    // Shade inward: help positioning bends toward the paint.
    spot = lerpP(spot, rim, 0.35);
  } else if (defCoach === "perim") {
    // Extend: press toward the assignment, conceding the lane.
    spot = pushOut(spot, rim, 0.035);
  }
  if (scheme === "switch") {
    // Switch-tight: play the chest, no gap to slip through.
    spot = defenderSpot(anchorSpot, rim, 0);
  }
  // Phase 14: HC exotic geometry (presentation only — same scale as above).
  if (adj === "BLITZ") {
    // Show high on the ball: two steps toward the ball-side.
    spot = lerpP(spot, anchorSpot, 0.25);
  } else if (adj === "DROP_DEEP") {
    // Sink to the paint: concede the pull-up, protect the rim.
    spot = lerpP(spot, rim, 0.3);
  } else if (adj === "TOP_LOCK") {
    // Deny: chest the cutter, no gap over the top.
    spot = defenderSpot(anchorSpot, rim, 0);
  } else if (adj === "SWITCH_ALL") {
    // Everything chest-to-chest, no help gap anywhere.
    spot = defenderSpot(anchorSpot, rim, 0);
  }
  if (focusSpot && (p.slot === "C" || p.slot === "PF")) {
    // Rim protection tilts toward the focus target (attention, not outcomes).
    spot = lerpP(spot, focusSpot, 0.25);
  }
  return spot;
}

// ---- develop patterns (12F/12I): off-ball moves parallel with delivery ----
// Returns [{id, to, delay}] — never the shooter (he gathers); at most 3.
export function developTargets(five, arch, shooterId, assistId, offCoach, seq, attackLeft) {
  offCoach = offPhilOf(offCoach); // Phase 15: accepts phil string or any coach/HC shape
  const movers = five.filter((p) => p.id !== shooterId && p.id !== assistId);
  if (!movers.length) return [];
  // Coaching flavors the menu (deterministic pick, still seq-hashed).
  const pats = offCoach === "paint" ? ["post", "pick", "cut", "swing"]
    : offCoach === "bombs" ? ["swing", "cut", "pick", "post"]
    : ["swing", "post", "cut", "pick"];
  const pat = pats[Math.floor(h01(seq * 31 + 7) * pats.length) % pats.length];
  const bySlot = {};
  for (const p of movers) (bySlot[p.slot] = bySlot[p.slot] || []).push(p);
  const first = (s) => (bySlot[s] || [])[0];
  const out = [];
  const put = (p, zn, delay) => { if (p) out.push({ id: p.id, to: zonePos(zn, attackLeft), delay }); };
  if (pat === "post") {
    put(first("C") || first("PF"), "RIGHT_LOW_POST", 0);
    put(first("PF") || first("SF"), "LEFT_ELBOW", 90);
    put(first("SG") || first("SF"), "LEFT_CORNER", 170);
  } else if (pat === "cut") {
    put(first("SG") || first("SF"), "HIGH_POST", 0);
    put(first("SF") || first("SG"), "RIGHT_CORNER", 110);
    put(first("PF") || first("C"), "RIGHT_ELBOW", 190);
  } else if (pat === "pick") {
    put(first("PF") || first("C"), "RIGHT_SLOT", 0);
    put(first("PG") || first("SG"), "LEFT_SLOT", 100);
    put(first("SF") || first("SG"), "LEFT_CORNER", 180);
  } else { // swing
    put(first("SG"), "LEFT_WING", 0);
    put(first("SF"), "RIGHT_WING", 90);
    put(first("C") || first("PF"), "HIGH_POST", 170);
  }
  return out.slice(0, 3);
}

// Deterministic teammate de-collision (presentation only): two mates
// sharing a near-identical half-court target get a small fixed stagger
// (anchor = first in order, featured first on offense). No RNG, no
// rendered reads; ~one body width. Keeps all ten readable when archetypes
// converge (two stretch bigs → same HIGH_POST, help-bent bigs pile up).
const CL = (v) => Math.min(0.985, Math.max(0.015, v));
function separateTargets(group, anchorId) {
  const ids = Object.keys(group);
  if (anchorId) ids.sort((a, b) => (a === anchorId ? -1 : 0) - (b === anchorId ? -1 : 0));
  const A = 1280 / 691, STEP = 0.07;
  // Up to four sweeps: a nudge away from one mate can approach another in
  // a crowded paint — re-verify after each pass (measured: the worst
  // feat/focus pileup converges on sweep 4, then holds). Still fully
  // deterministic (fixed order, fixed step, capped sweeps).
  for (let sweep = 0; sweep < 4; sweep++) {
    let moved = false;
    for (let j = 1; j < ids.length; j++) {
      const b = group[ids[j]];
      for (let i = 0; i < j; i++) {
        const a = group[ids[i]];
        const dx = b.to.x - a.to.x, dy = (b.to.y - a.to.y) * A;
        const d = Math.hypot(dx, dy);
        if (d < 0.05) {
          let ux, uy;
          if (d > 1e-6) { ux = dx / d; uy = dy / d; }
          else { ux = (j % 2 ? 1 : -1); uy = 0.6; const L = Math.hypot(ux, uy); ux /= L; uy /= L; }
          b.to = { x: CL(b.to.x + ux * STEP), y: CL(b.to.y + (uy * STEP) / A) };
          moved = true;
          break; // one stagger per mate per sweep
        }
      }
    }
    if (!moved) break;
  }
}
// Half-court establish targets for both sides (12F/12J).
// offFive/defFive: [{id, slot}] active markers' players; offCoach/defCoach:
// live S.coach states. Returns {off: {id: {to, role}}, def: {id: {to, role}}}.
// Defenders anchor on same-slot matchup spots (matchFor convention); help
// bends read the defensive coach + focus target. All deterministic.
export function halfCourtTargets(offFive, defFive, offCoach, defCoach, archById, attackLeft) {
  const offC = offPhilOf(offCoach); // Phase 15: phil string or any coach/HC shape
  const defC = (defCoach && defCoach.def) || "balanced";
  const featId = offCoach && offCoach.featId;
  const focusId = defCoach && defCoach.focusId;
  const rim = attackRim(attackLeft);
  const A = (id) => (archById && archById[id]) || archOf({ id, slot: "SF" });
  const off = {};
  for (const p of offFive) {
    const a = A(p.id);
    off[p.id] = { to: offSpotFor(p, a, offC, featId, attackLeft), role: a.big ? "POST" : "SPOT_UP" };
  }
  const focusSpot = (focusId && off[focusId]) ? off[focusId].to : null;
  // Phase 13C: scheme shapes the shell. A 2-3 zone guards AREAS (ball-side
  // two up top, three across the paint) instead of matchup anchors; a
  // switching shell plays every matchup chest-to-chest.
  const scheme = (defCoach && defCoach.scheme) || "man";
  const adj = (defCoach && defCoach.adj) || null;
  const ZONE_AREAS = ["TOP", "LEFT_ELBOW", "RIGHT_ELBOW", "LEFT_LOW_POST", "RIGHT_LOW_POST"];
  const def = {};
  defFive.forEach((p, i) => {
    if (scheme === "zone23" || adj === "ZONE_131") {
      def[p.id] = { to: zonePos(ZONE_AREAS[i % ZONE_AREAS.length], attackLeft), role: adj === "ZONE_131" ? "EXOTIC_ZONE" : "ZONE" };
      return;
    }
    // Phase 14: BOX_AND_1 — the focus defender shadows chest-to-chest, the
    // other four guard zone areas (presentation only, same areas as zone23).
    if (adj === "BOX_AND_1" && focusId) {
      if (p.id === focusId || p.slot === (offFive.find((o) => o.id === focusId) || {}).slot) {
        const mate = offFive.find((o) => o.id === focusId) || offFive[i % Math.max(1, offFive.length)];
        const anchor = (mate && off[mate.id] && off[mate.id].to) || zonePos("TOP", attackLeft);
        def[p.id] = { to: defenderSpot(anchor, rim, 0), role: "SHADOW" };
        return;
      }
      def[p.id] = { to: zonePos(ZONE_AREAS[(i + 1) % ZONE_AREAS.length], attackLeft), role: "EXOTIC_ZONE" };
      return;
    }
    const mate = offFive.find((o) => o.slot === p.slot) || offFive[i % Math.max(1, offFive.length)];
    const anchor = (mate && off[mate.id] && off[mate.id].to) || zonePos("TOP", attackLeft);
    def[p.id] = {
      to: defSpotFor(p, i, anchor, rim, defC, focusSpot, scheme, adj),
      role: adj === "BLITZ" ? "BLITZ" : adj === "SWITCH_ALL" ? "SWITCH" : adj === "TOP_LOCK" ? "DENY" : adj === "DROP_DEEP" ? "SINK" : defC === "prop" && (p.slot === "C" || p.slot === "PF") ? "RIM_PROTECT"
        : scheme === "switch" ? "SWITCH" : "MATCHUP",
    };
  });
  // Teammate de-collision AFTER all anchors resolve (roles/spacing kept).
  separateTargets(off, featId);
  separateTargets(def, null);
  return { off, def };
}
