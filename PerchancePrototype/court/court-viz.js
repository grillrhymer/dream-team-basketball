/* 2D court visualization — PHASE 7 (defensive events + free throws).
   Full-spec architecture (one module per concern in later phases):
   CourtVisualizer / PlayerMarker / BallVisualizer / CourtZoneManager /
   EventQueue / EventVisualizer / MovementController / PossessionVisualizer /
   ShotVisualizer / PassVisualizer / EffectManager / GameUIController.
   Phase 1 (done): static court image, 10 markers, names, numbers, ball.
   Phase 2 (done): interpolation, zones, ball-follows-owner, dev test.
   Phase 3 (done): event queue (MOVE/PASS/WAIT/PARALLEL), live-receiver
     passing, generation-token cancel, FREE + reset, dev test.
   Phase 4 (done): SHOOTING ball state + SHOOT queue event, rim targeting
     from attack direction, fake-height arc (scale 1→1.3→1), deterministic
     miss deflection → FREE, ScorePresenter commit-on-arrival, reusable
     showCourtEffect (SCORE; STEAL/BLOCK/OREB/FOUL/AND-1 later).
   Phase 5 (done): REBOUND + POSSESSION_CHANGE queue events, explicit
     possession metadata (possessionTeam / attackingDirection / ballOwner),
     rebound crash (nearest markers collapse, deterministic ring spots),
     smooth FREE → HELD pickup (no teleport), DREB/OREB effects, OREB keeps
     possession + direction, DREB flips possession exactly once and reverses
     direction, formation reset reuses zones.js + defenderSpot.
   Phase 7 (done): TURNOVER / STEAL / BLOCK / FOUL / FREE_THROW queue
     events, deterministic block deflection (blockTo: shot path stops
     short of the rim, then the rim-relative fallback, ends FREE with
     no owner and never awards possession), shared shot-arrival core
     for SHOOT + FREE_THROW (effect once, then scoreAfter adopted
     verbatim), restrained defensive-event effects. Inputs stay
     authoritative (from the sim via the adapter) — the viz never
     selects stealers, blockers, rebounders, or FT outcomes.
   Phase 8 (done): presentation/polish — deterministic nameplate
     deconfliction (candidate anchors + hysteresis, throttled, no per-frame
     layout work), visual hierarchy (handler ring, shooter/winner/thief/
     blocker emphasis, selection outline), explicit layering
     (dots < highlights < ball < tags < effects), click-to-select with a
     live-data-only panel, responsive sizing, team ring treatments.
   The visualizer NEVER decides gameplay: winner/type/possession/stats
   arrive as input event data (ultimately from the sim); it only presents. */

import { ZONES, SLOT_ZONES, zonePos } from "./zones.js";

export const MARK_BLUE = "#2f7bff"; // Team A (§2)
export const MARK_RED = "#e03232"; // Team B (§2)

// Measured rim centers in normalized court coords (from src/court/court.jpg).
export const LEFT_RIM = { x: 0.032, y: 0.467 };
export const RIGHT_RIM = { x: 0.977, y: 0.484 };

// Phase 4 §2: single rim resolver — attackLeft → left rim, else right rim.
// One code path for both directions; never duplicate shot logic per side.
export function attackRim(attackLeft) {
  return attackLeft ? LEFT_RIM : RIGHT_RIM;
}

// §5 + §19: mirror a logical position when attacking the other basket.
export function mirrorX(p) {
  return { x: 1 - p.x, y: p.y };
}

// §4: single conversion point from logical coords to screen pixels.
export function courtToScreen(container, p) {
  const r = container.getBoundingClientRect();
  return { x: p.x * r.width, y: p.y * r.height };
}

// Architectural split (§2-arch): three separate concepts.
//   logical  = WHERE the viz was told to go (normalized zone target)
//   rendered = WHERE the marker currently appears (interpolating)
//   sim      = WHAT the engine decided (never stored here)
const BASE_SPEED = 0.5; // normalized court-units per second at 1x
const MIN_DUR = 0.12; // animations stay readable, never instant (§20)
const MAX_DUR = 2.5;

// Phase 12: marker locomotion easing peaks at ~1.57x average velocity
// (believable accelerate/decelerate for top-down dots; the old cubic peaked
// at 3x and read as darting).
function easeInOutSine(t) {
  return 0.5 - 0.5 * Math.cos(Math.PI * t);
}

function surnameOf(name) {
  const parts = String(name || "?").trim().split(/\s+/);
  return (parts[parts.length - 1] || "?").toUpperCase();
}

let numsCache = null; // §3: reference existing data, never duplicate it
async function loadNums() {
  if (numsCache) return numsCache;
  try {
    const r = await fetch("src/jersey-numbers.json");
    const j = await r.json();
    numsCache = j.numbers || {};
  } catch {
    numsCache = {}; // §38: degrade gracefully, never crash the game
  }
  return numsCache;
}

function numberFor(p, nums) {
  const key = `${p.season}:${p.tm}:${p.id}`;
  const raw = nums[key];
  if (!raw) return "–";
  return String(raw).split(",")[0].trim();
}

function clampCourt(p) {
  return { x: Math.min(0.985, Math.max(0.015, p.x)), y: Math.min(0.985, Math.max(0.015, p.y)) };
}

// §8 (Phase-1/2 static form): defender between matchup and the rim attacked.
// Gap + lateral stagger are presentation-only (§28) so markers stay readable.
export function defenderSpot(matchup, rim, lateral) {
  let dx = rim.x - matchup.x, dy = rim.y - matchup.y;
  const dist = Math.hypot(dx, dy) || 1;
  dx /= dist; dy /= dist;
  // If the matchup is already on the rim, shrink the gap instead of crushing
  // the defender into the sideline — stays between, stays visible.
  const effGap = Math.min(0.095, Math.max(0.02, dist * 0.55));
  const px = -dy * (lateral || 0), py = dx * (lateral || 0);
  let p = { x: matchup.x + dx * effGap + px, y: matchup.y + dy * effGap + py };
  // Screen-space minimum separation (aspect-corrected): circles are ~0.036
  // units wide, so keep centers ≥0.05 apart or markers stack visually.
  const A = 1280 / 691;
  let vx = p.x - matchup.x, vy = (p.y - matchup.y) * A;
  const L = Math.hypot(vx, vy);
  const MIN_D = 0.05;
  if (L < MIN_D) {
    const s = MIN_D / Math.max(L, 1e-6);
    p = { x: matchup.x + vx * s, y: matchup.y + (vy * s) / A };
  }
  return clampCourt(p);
}

// Phase 8: relative luminance of a #rgb/#rrggbb fill (0..1) for jersey-
// number contrast. Unknown formats → dark (white digits, the old look).
function luminance(color) {
  const m = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(String(color || "").trim());
  if (!m) return 0;
  let h = m[1];
  if (h.length === 3) h = h.split("").map((c) => c + c).join("");
  const c = [0, 2, 4].map((i) => {
    const v = parseInt(h.slice(i, i + 2), 16) / 255;
    return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}

// Phase 8: tiny rect helpers for label deconfliction (all normalized or
// all px — just consistent per call). Pure math, no DOM.
function labRect(cx, cy, hw, hh) {
  return { x0: cx - hw, y0: cy - hh, x1: cx + hw, y1: cy + hh };
}
function labInter(a, b) {
  const w = Math.min(a.x1, b.x1) - Math.max(a.x0, b.x0);
  const h = Math.min(a.y1, b.y1) - Math.max(a.y0, b.y0);
  return w > 0 && h > 0 ? w * h : 0;
}
function escHtml(s) {
  return String(s ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
}

export class PlayerMarker {
  // Presentation only (§35): no gameplay decisions, ever.
  constructor(p, color) {
    this.id = p.id;
    this._team = p.team || null; // presentation-side roster metadata (Phase 5:
    this._slot = p.slot || null; // formation reset + crash matchup grouping)
    this.logical = { x: 0.5, y: 0.5 }; // target (normalized)
    this.rendered = { x: 0.5, y: 0.5 }; // current (normalized, interpolating)
    this._from = { x: 0.5, y: 0.5 };
    this._t0 = 0;
    this._dur = 0;
    // Phase 12: visual choreography state (presentation labels only — the
    // sim never reads these). phase: TIPOFF|TRANSITION|INBOUND|HALFCOURT;
    // role: BALL_HANDLER|RIM_RUNNER|WING_RUNNER|TRAILER|RETREAT|SPOT_UP|
    // POST|CUTTER|SCREENER|MATCHUP|RIM_PROTECT|INBOUNDER|RECEIVER|...
    this._vis = { phase: "HALFCOURT", role: null };
    this.tagAnchor = "b"; // Phase 8: current label anchor (b/a/l/r)
    this.el = document.createElement("div");
    // Phase 8: team ring treatment (ta = single ring, tb = double ring —
    // distinguishable beyond fill hue) + click-to-select target.
    this.el.className = "cmk" + (p.team === "B" ? " cmk-tb" : " cmk-ta");
    this.el.innerHTML = `<div class="cdot" style="--mk:${color}"><span>–</span><div class="hring"></div></div><div class="ctag">?</div>`;
    this.dot = this.el.querySelector(".cdot span");
    this.tag = this.el.querySelector(".ctag");
    this.tag.textContent = surnameOf(p.name);
    this.tag.setAttribute("aria-hidden", "true");
    this.el.title = p.name || "";
    this.el.setAttribute("aria-label", p.name || "");
    this.el.setAttribute("role", "button");
    // Phase 8: jersey-number contrast — dark digits on light fills.
    try {
      if (luminance(color) > 0.55) {
        this.dot.style.color = "#14100a";
        this.dot.style.textShadow = "0 1px 2px rgba(255,255,255,.7)";
      }
    } catch { /* cosmetic only */ }
    this.tag.style.transform = "translate(-50%, 12px)";
  }
  setNumber(n) {
    this.dot.textContent = n;
  }
  // Instant placement (initial setup, resets) — NOT ordinary movement.
  setPosition(p) {
    this.logical = { ...p };
    this.rendered = { ...p };
    this._from = { ...p };
    this._dur = 0;
    this._paint();
  }
  // Ordinary movement (§1): always interpolated, never teleports.
  // Phase 12: velocity-capped — the old bare MIN_DUR floor let short hops
  // (≈0.15) finish in 0.12s (≈1.4u/s zips). Duration now also floors at
  // dist/VMAX so hops travel, never dart (peak ≈1.5× the capped average).
  moveTo(p, speedMult = 1) {
    const target = clampCourt(p);
    const dist = Math.hypot(target.x - this.rendered.x, target.y - this.rendered.y);
    if (dist < 0.0005) { this.logical = target; return; }
    const mult = Math.max(0.25, speedMult || 1);
    this._from = { ...this.rendered };
    this.logical = target;
    this._t0 = performance.now();
    this._dur = Math.min(MAX_DUR, Math.max(dist / (BASE_SPEED * mult), dist / (0.9 * mult), 0.05)) * 1000;
  }
  settled() {
    return this._dur === 0;
  }
  // Phase 5 §19: freeze in place (interruption). Logical follows rendered
  // so no snap frame is ever painted afterward.
  cancelMove() {
    this.logical = { ...this.rendered };
    this._from = { ...this.rendered };
    this._dur = 0;
  }
  update(now) {
    if (!this._dur) return;
    const t = Math.min(1, (now - this._t0) / this._dur);
    const e = easeInOutSine(t);
    this.rendered = {
      x: this._from.x + (this.logical.x - this._from.x) * e,
      y: this._from.y + (this.logical.y - this._from.y) * e,
    };
    if (t >= 1) { this.rendered = { ...this.logical }; this._dur = 0; }
    this._paint();
  }
  _paint() {
    this.el.style.left = `${this.rendered.x * 100}%`;
    this.el.style.top = `${this.rendered.y * 100}%`;
  }
}

// Phase 12.3 — referee marker. Presentation only (never the sim): 3 refs
// (R1 crew chief, R2, U) work the game in a triangle (Rule 2: crew chief +
// referee + umpire). Same movement core as PlayerMarker (interpolated
// moveTo, instant setPosition, freeze) but a striped-shirt dot, an R-tag,
// no team/slot, no selection, no label deconfliction, no stats. Refs live
// in viz.refs — never in viz.markers — so formations, crashes, separation,
// possession flips and counts never see them.
export class RefMarker {
  constructor(tag) {
    this.id = tag;
    this._team = null;
    this._slot = null;
    this.logical = { x: 0.5, y: 0.9 };
    this.rendered = { x: 0.5, y: 0.9 };
    this._from = { x: 0.5, y: 0.9 };
    this._t0 = 0;
    this._dur = 0;
    this._vis = { phase: "OFFICIATING", role: "TRAIL" };
    this.el = document.createElement("div");
    this.el.className = "cref";
    this.el.innerHTML = `<div class="rdot"></div><div class="rtag">${tag}</div>`;
    this.el.setAttribute("aria-hidden", "true");
  }
  moveTo(p, speedMult = 1) {
    const target = clampCourt(p);
    const dist = Math.hypot(target.x - this.rendered.x, target.y - this.rendered.y);
    if (dist < 0.0005) { this.logical = target; return; }
    const mult = Math.max(0.25, speedMult || 1);
    this._from = { ...this.rendered };
    this.logical = target;
    this._t0 = performance.now();
    this._dur = Math.min(MAX_DUR, Math.max(dist / (BASE_SPEED * mult), dist / (0.9 * mult), 0.05)) * 1000;
  }
  setPosition(p) {
    this.logical = { ...p };
    this.rendered = { ...p };
    this._from = { ...p };
    this._dur = 0;
    this._paint();
  }
  settled() { return this._dur === 0; }
  cancelMove() {
    this.logical = { ...this.rendered };
    this._from = { ...this.rendered };
    this._dur = 0;
  }
  update(now) {
    if (!this._dur) return;
    const t = Math.min(1, (now - this._t0) / 1000);
    const e = easeInOutSine(t);
    this.rendered = {
      x: this._from.x + (this.logical.x - this._from.x) * e,
      y: this._from.y + (this.logical.y - this._from.y) * e,
    };
    if (t >= 1) { this.rendered = { ...this.logical }; this._dur = 0; }
    this._paint();
  }
  _paint() {
    this.el.style.left = `${this.rendered.x * 100}%`;
    this.el.style.top = `${this.rendered.y * 100}%`;
  }
}

export class BallVisualizer {
  // Independent object (§9) with explicit states (§1 + Phase 4 §1):
  //   HELD     — trails ballOwner.rendered + offset (presentation only)
  //   PASSING  — interpolates passer → receiver's LIVE position (§3), then
  //              transfers ownership only on visual arrival (§2). A pass
  //              ALWAYS ends with a new owner; never ends FREE.
  //   SHOOTING — detached from the shooter (owner = null), animates
  //              independently shooter → attacking rim with a fake-height
  //              arc (scale 1 → 1.30 → 1). NOT a pass: no ownership
  //              transfer. MADE parks at the rim; MISSED deflects to a
  //              deterministic endpoint and ends FREE. Later phases treat
  //              these endings (make/transition, miss/rebound) differently.
  //   FREE     — no owner, eases to an explicit position (Phase 3: endpoint
  //              only; rebounds/loose-ball gameplay comes later)
  constructor(el) {
    this.el = el || document.createElement("div");
    if (!el) {
      this.el.className = "cball";
      this.el.innerHTML = "<i></i>";
      this.el.title = "Ball";
    }
    this._ballInner = this.el.querySelector("i") || this.el;
    this.owner = null;
    this.state = "HELD";
    this.rendered = { x: 0.32, y: 0.52 };
    this.offset = { x: 0.024, y: 0.017 };
    this._pass = null; // { receiver, from, t0, dur, resolve }
    this._shot = null; // { from, rim, missTo, made, t0, dur, hopT0, hopDur, hopping, resolve }
    this._pickup = null; // { marker, from, t0, dur, resolve } (Phase 5: FREE → HELD)
    this._freeTarget = null;
    this.lastShot = null; // { from, rim, end, made } — read-only trace for tests
    this.lastPickup = null; // { from, end, winnerId } — read-only trace for tests
  }
  setOwner(marker) {
    this.owner = marker || null;
    if (this.owner) this.state = "HELD";
  }
  ownerId() {
    return this.owner ? this.owner.id : null;
  }
  // §2: one clear passing API. Never snaps: starts from the current rendered
  // spot, tracks the receiver live, resolves true only on arrival.
  passTo(receiver, speedMult = 1) {
    this._finishPass(false);
    this._finishPickup(false);
    const mult = Math.max(0.25, speedMult || 1);
    return new Promise((resolve) => {
      if (!receiver) { resolve(false); return; }
      const dist = Math.hypot(receiver.rendered.x - this.rendered.x, receiver.rendered.y - this.rendered.y);
      // §4: distance-based, clamped, speed-scaled, always detectable.
      const dur = Math.max(0.16, Math.min(0.95, Math.max(0.25, dist / 1.6)) / mult);
      this._pass = { receiver, from: { ...this.rendered }, t0: performance.now(), dur: dur * 1000, resolve };
      this.state = "PASSING";
    });
  }
  _finishPass(arrived) {
    const p = this._pass;
    this._pass = null;
    if (p) {
      if (arrived) {
        this.owner = p.receiver;
        this.state = "HELD";
      }
      p.resolve(arrived);
    } else if (arrived) {
      this.state = "HELD";
    }
  }
  cancelPass() {
    this._finishPass(false);
    if (this.state === "PASSING") this.state = this.owner ? "HELD" : "FREE";
  }
  // Phase 4 §1/§5/§9: a shot is NOT a pass. Detach (owner = null),
  // animate shooter → rim with a fake-height arc, then:
  //   made → park at rim (owner stays null; score commits via queue)
  //   miss → deterministic hop rim → missTo, end FREE (no rebounder here)
  // result/missTo are INPUT data (from the sim, or test events) — the
  // visualizer never decides made/miss or where a miss goes beyond the
  // deterministic fallback below. Returns a promise resolving on arrival.
  shootTo(rim, opts = {}) {
    this._finishPass(false);
    this._finishShot(false);
    this._finishPickup(false);
    const mult = Math.max(0.25, opts.speed || 1);
    const made = opts.result !== "MISSED";
    // §10: deterministic miss endpoint — explicit input wins, else a fixed
    // fallback offset off the rim (outward + slightly down). No randomness.
    const missTo = made ? null : clampCourt(opts.missTo || {
      x: rim.x + (rim.x < 0.5 ? 0.055 : -0.055),
      y: rim.y + 0.045,
    });
    return new Promise((resolve) => {
      const from = { ...this.rendered }; // §4: wherever the ball/shooter is NOW
      const dist = Math.hypot(rim.x - from.x, rim.y - from.y);
      // §6: slightly more dramatic than a pass, still sim-fast. The
      // readability floor applies AFTER speed scaling so 4x stays visible.
      const dur = Math.max(0.22, Math.min(1.3, Math.max(0.45, dist / 1.1)) / mult);
      this.owner = null;
      this.state = "SHOOTING";
      this._shot = {
        from, rim: { ...rim }, legEnd: { ...rim }, missTo, made,
        blocked: false,
        t0: performance.now(), dur: dur * 1000,
        hopT0: 0, hopDur: Math.max(0.18, 0.3 / mult) * 1000, hopping: false,
        resolve,
      };
    });
  }
  _finishShot(arrived) {
    const s = this._shot;
    this._shot = null;
    if (s) {
      if (arrived) {
        const end = s.made ? { ...s.rim } : { ...s.missTo };
        this.rendered = end;
        this._paint(1);
        this.owner = null;
        // Made parks at the rim awaiting the commit + later transition;
        // missed ends as a visibly loose ball. Both are ownerless.
        this.state = "FREE";
        this._freeTarget = end;
        this.lastShot = { from: s.from, rim: s.rim, end, made: s.made, blocked: !!s.blocked };
      } else if (this.state === "SHOOTING") {
        this.state = this.owner ? "HELD" : "FREE";
      }
      s.resolve({ arrived, made: s.made });
    }
  }
  cancelShot() {
    this._finishShot(false);
  }
  // §1 FREE: no owner, holds an explicit spot. No gameplay attached yet.
  setFree(pos) {
    this._finishPass(false);
    this._finishPickup(false);
    this.owner = null;
    this.state = "FREE";
    this._freeTarget = { ...pos };
  }
  // Phase 5 §5: smooth FREE → HELD pickup. Interpolates from the current
  // loose-ball spot to the winner's LIVE rendered position (the rebounder
  // keeps closing during the pickup), then attaches — never teleports.
  // The ball state stays FREE throughout and becomes HELD only on arrival.
  pickupBy(marker, speedMult = 1) {
    this._finishPass(false);
    this._finishShot(false);
    this._finishPickup(false);
    const mult = Math.max(0.25, speedMult || 1);
    return new Promise((resolve) => {
      if (!marker) { resolve({ arrived: false }); return; }
      const from = { ...this.rendered };
      const dist = Math.hypot(marker.rendered.x - from.x, marker.rendered.y - from.y);
      // Short but readable; floor applies after scaling so 4x stays visible.
      const dur = Math.max(0.18, Math.min(0.6, Math.max(0.2, dist / 1.2)) / mult);
      this.owner = null;
      this.state = "FREE";
      this._pickup = { marker, from, t0: performance.now(), dur: dur * 1000, resolve };
    });
  }
  _finishPickup(arrived) {
    const p = this._pickup;
    this._pickup = null;
    if (p) {
      if (arrived) {
        this.rendered = { ...p.marker.rendered };
        this._paint(1);
        this.owner = p.marker;
        this.state = "HELD";
        this.lastPickup = { from: p.from, end: { ...this.rendered }, winnerId: p.marker.id };
      }
      p.resolve({ arrived });
    }
  }
  // Phase 7: nudge a FREE ball with no owner (loose-ball drift only).
  driftTo(pos) {
    if (this.state === "FREE") this._freeTarget = { ...pos };
  }
  // Phase 7 §7/§8: a blocked shot is presented, never decided. The first
  // leg flies from → blockPoint (explicit input wins, else a deterministic
  // presentation-only point on the shot path short of the rim), then the
  // ball deflects blockPoint → missTo (explicit input wins, else the same
  // rim-relative fallback as an ordinary miss). Ends FREE with no owner.
  // No randomness, no possession award — the existing REBOUND pipeline
  // handles whatever the sim produces next.
  blockTo(rim, opts = {}) {
    this._finishPass(false);
    this._finishShot(false);
    this._finishPickup(false);
    const mult = Math.max(0.25, opts.speed || 1);
    const from = { ...this.rendered };
    const R = { ...rim };
    const blockPoint = clampCourt(opts.blockTo || opts.deflectAt || {
      x: R.x + (from.x - R.x) * 0.22,
      y: R.y + (from.y - R.y) * 0.22,
    });
    const missTo = clampCourt(opts.missTo || {
      x: R.x + (R.x < 0.5 ? 0.055 : -0.055),
      y: R.y + 0.045,
    });
    return new Promise((resolve) => {
      const dist = Math.hypot(blockPoint.x - from.x, blockPoint.y - from.y);
      const dur = Math.max(0.18, Math.min(1.1, Math.max(0.35, dist / 1.1)) / mult);
      this.owner = null;
      this.state = "SHOOTING";
      this._shot = {
        from, rim: R, legEnd: blockPoint, missTo, made: false, blocked: true,
        t0: performance.now(), dur: dur * 1000,
        hopT0: 0, hopDur: Math.max(0.18, 0.3 / mult) * 1000, hopping: false,
        resolve,
      };
    });
  }
  cancelPickup() {
    this._finishPickup(false);
  }
  snapTo(p) {
    this.rendered = { ...p };
    this._paint(1);
  }
  update(dt, now) {
    if (this.state === "SHOOTING" && this._shot) {
      const s = this._shot;
      if (!s.hopping) {
        const t = Math.min(1, (now - s.t0) / s.dur);
        // §5: smooth flight with a fake-height arc — visually distinct
        // from the small pass lift (1 → ~1.30 → 1, not pass's 1.12).
        const e = t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2;
        this.rendered = {
          x: s.from.x + (s.legEnd.x - s.from.x) * e,
          y: s.from.y + (s.legEnd.y - s.from.y) * e,
        };
        this._paint(1 + 0.3 * Math.sin(Math.PI * t));
        if (t >= 1) {
          if (s.made) {
            this._finishShot(true);
          } else {
            s.hopping = true;
            s.hopT0 = now;
          }
        }
        return;
      }
      // Miss deflection leg: short deterministic hop rim → endpoint.
      const t = Math.min(1, (now - s.hopT0) / s.hopDur);
      const e = t * t * (3 - 2 * t);
      this.rendered = {
        x: s.legEnd.x + (s.missTo.x - s.legEnd.x) * e,
        y: s.legEnd.y + (s.missTo.y - s.legEnd.y) * e,
      };
      this._paint(1 + 0.15 * Math.sin(Math.PI * t));
      if (t >= 1) this._finishShot(true);
      return;
    }
    if (this.state === "PASSING" && this._pass) {
      const p = this._pass;
      const t = Math.min(1, (now - p.t0) / p.dur);
      // §5: snappy — fast middle, soft catch (easeInOutQuad, not floaty).
      const e = t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2;
      // §3: retarget every frame so a moving receiver is met cleanly.
      const tx = p.receiver.rendered.x, ty = p.receiver.rendered.y;
      this.rendered = {
        x: p.from.x + (tx - p.from.x) * e,
        y: p.from.y + (ty - p.from.y) * e,
      };
      // §6: subtle lift arc, cosmetic only (scale 1 → 1.12 → 1).
      this._paint(1 + 0.12 * Math.sin(Math.PI * t));
      if (t >= 1) {
        this.rendered = { x: tx, y: ty };
        this._paint(1);
        this._finishPass(true);
      }
      return;
    }
    if (this.state === "FREE" && this._freeTarget) {
      // Phase 5 pickup leg: converge on the winner's LIVE position, then
      // attach. State stays FREE until arrival — no teleport frame.
      if (this._pickup) {
        const u = this._pickup;
        const t = Math.min(1, (now - u.t0) / u.dur);
        const e = t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2;
        const tx = u.marker.rendered.x, ty = u.marker.rendered.y;
        this.rendered = {
          x: u.from.x + (tx - u.from.x) * e,
          y: u.from.y + (ty - u.from.y) * e,
        };
        this._paint(1);
        if (t >= 1) this._finishPickup(true);
        return;
      }
      const k = 1 - Math.exp(-8 * Math.max(0.001, dt));
      this.rendered = {
        x: this.rendered.x + (this._freeTarget.x - this.rendered.x) * k,
        y: this.rendered.y + (this._freeTarget.y - this.rendered.y) * k,
      };
      this._paint(1);
      return;
    }
    // HELD (or fallback): trail the owner.
    const anchor = this.owner
      ? { x: this.owner.rendered.x + this.offset.x, y: this.owner.rendered.y + this.offset.y }
      : this.rendered;
    const k = 1 - Math.exp(-10 * Math.max(0.001, dt)); // frame-rate independent trail
    this.rendered = {
      x: this.rendered.x + (anchor.x - this.rendered.x) * k,
      y: this.rendered.y + (anchor.y - this.rendered.y) * k,
    };
    this._paint(1);
  }
  _paint(scale) {
    this.el.style.left = `${this.rendered.x * 100}%`;
    this.el.style.top = `${this.rendered.y * 100}%`;
    this.el.style.transform = `translate(-50%,-50%) scale(${scale || 1})`;
  }
}

// Phase 4 §12: reusable presentation feedback. One entry point —
// showCourtEffect({ type, text, position }) — so STEAL / BLOCK / OREB /
// FOUL / AND-1 can reuse it later. Score feedback only for now.
// Effects are pure presentation (no gameplay), auto-expire, and are fully
// cleared by reset() so a cancelled shot leaves nothing behind (§19).
export class EffectManager {
  constructor(container) {
    this.container = container;
    this._els = new Set();
    this._timers = new Set();
  }
  show({ type = "SCORE", text = "+2", position = { x: 0.5, y: 0.5 }, speed = 1 } = {}) {
    if (!this.container) return null;
    const mult = Math.max(0.25, speed || 1);
    const el = document.createElement("div");
    el.className = `ceff ceff-${type}`;
    if (/\+3/.test(String(text))) el.classList.add("ceff-gold");
    el.innerHTML = `<span class="ceff-ring"></span><span class="ceff-text">${String(text).replace(/[<>&"]/g, (c) => ({ "<": "&lt;", ">": "&gt;", "&": "&amp;", '"': "&quot;" }[c]))}</span>`;
    el.style.left = `${position.x * 100}%`;
    el.style.top = `${position.y * 100}%`;
    // §18: readable at 4x — effect floor 0.55s even when game speed is high.
    const ms = Math.max(550, 1200 / mult);
    el.style.setProperty("--ceff-ms", `${ms}ms`);
    this.container.appendChild(el);
    this._els.add(el);
    const timer = setTimeout(() => {
      this._timers.delete(timer);
      this._els.delete(el);
      el.remove();
    }, ms + 60);
    this._timers.add(timer);
    return el;
  }
  clear() {
    for (const t of this._timers) clearTimeout(t);
    this._timers.clear();
    for (const el of this._els) el.remove();
    this._els.clear();
  }
  get count() {
    return this._els.size;
  }
}

// Phase 4 §8: presentation-side scoreboard. The viz NEVER calculates the
// authoritative score — commitScore only records what the resolved visual
// basket tells it (points/result arrive as input data, ultimately from the
// sim). Display updates exactly once, on visual arrival, never before.
export class ScorePresenter {
  constructor() {
    this.display = { A: 0, B: 0 };
    this.commits = 0;
    this.onUpdate = null; // hook for rendering the visible scoreboard
  }
  setScore(a, b) {
    this.display = { A: a | 0, B: b | 0 };
    if (this.onUpdate) this.onUpdate({ ...this.display }, this.commits);
  }
  commit(team, points) {
    const p = points | 0;
    if (team !== "A" && team !== "B") return { ...this.display };
    this.display[team] += p;
    this.commits++;
    if (this.onUpdate) this.onUpdate({ ...this.display }, this.commits);
    return { ...this.display };
  }
}

// §7: visualization-only sequential event queue (MOVE / PASS / SHOOT /
// REBOUND / POSSESSION_CHANGE, plus PARALLEL groups of MOVE+WAIT).
// Presentation only: events animate toward logical targets; they never
// decide outcomes.
export class EventQueue {
  constructor(viz) {
    this.viz = viz;
    this.items = [];
    this.current = null; // currently executing event (for status display)
    this._gen = 0;
    this._running = false;
  }
  get length() {
    return this.items.length;
  }
  post(ev) {
    this.items.push(ev);
    this.pump();
    return this;
  }
  postAll(list) {
    // Phase 8: each posted group starts with a clean emphasis slate —
    // the previous play's rings retire when the next play begins.
    this.viz.clearTransient();
    for (const ev of list) this.items.push(ev);
    this.pump();
    return this;
  }
  // §15: drop everything queued. The in-flight event is cancelled via gen.
  clear() {
    this.items.length = 0;
    this._gen++;
    this.current = null;
    // Phase 8: never leak a stale emphasis ring across a cancellation.
    this.viz.clearTransient();
  }
  // §15/§19: full safe reset — clear queue, cancel pass AND shot,
  // clear effects + any pending score presentation, restore HELD.
  // A cancelled shot never commits score afterward: SHOOT only commits
  // synchronously on visual arrival behind a gen check, so there is no
  // delayed mutation to leak — and reset also drops queued SHOOTs.
  // Phase 5: also cancels pickup + freezes all marker movement, so no
  // delayed possession flip can leak out of an interrupted rebound.
  reset(ownerMarker) {
    this.clear();
    const ball = this.viz.ball;
    if (ball) {
      ball.cancelPass();
      ball.cancelShot();
      ball.cancelPickup();
      if (ownerMarker) {
        ball.setOwner(ownerMarker);
        ball.snapTo({ x: ownerMarker.rendered.x + ball.offset.x, y: ownerMarker.rendered.y + ball.offset.y });
      } else if (ball.state === "SHOOTING") {
        ball.state = "FREE";
      }
    }
    if (this.viz.markers) for (const m of this.viz.markers) m.cancelMove();
    if (this.viz.refs) for (const r of this.viz.refs) r.cancelMove();
    if (this.viz.effects) this.viz.effects.clear();
  }
  async pump() {
    if (this._running) return;
    this._running = true;
    const gen = this._gen;
    while (this.items.length && gen === this._gen) {
      const ev = this.items.shift();
      this.current = ev;
      try {
        await this._exec(ev, gen);
      } catch {
        /* §38: one bad event never kills the queue */
      }
      if (gen !== this._gen) break;
    }
    this.current = null;
    this._running = false;
    // Re-arm if events arrived after we exited (post() already pumps, but
    // clear()+post() races are cheap to cover here).
    if (this.items.length && gen === this._gen) this.pump();
  }
  _exec(ev, gen) {
    if (ev.type === "PARALLEL" && Array.isArray(ev.events)) {
      // Phase 3: minimal grouping — concurrent MOVE/WAIT only.
      // Phase 12: generalized — any event types run concurrently (choreography
      // beats: off-ball MOVEs + delivery PASS, SHOOT + release reactions,
      // transition runs). Each sub-event keeps its own gen/cancel semantics;
      // the group resolves when all settle.
      return Promise.all(ev.events.map((s) => this._exec(s, gen)));
    }
    if (ev.type === "MOVE") {
      const speed = ev.speed || this.viz.speed;
      const delay = Math.max(0, ev.delayMs || 0);
      const go = () => {
        if (gen !== this._gen) throw new Error("cancelled");
        // Phase 13D fix A: an established ball-carrier never paints a path
        // across midcourt (over-and-back); the target clamps frontcourt-side.
        ev.marker.moveTo(this.viz.clampCarryTarget(ev.marker, ev.to), speed);
        return waitSettled(ev.marker, gen, this);
      };
      if (!delay) return go();
      // Staggered starts (transition runs, inbound reactions): gen-checked
      // wait first so cancellation never strands a late move.
      const ms = delay / Math.max(0.25, speed);
      return new Promise((resolve, reject) => {
        const t0 = performance.now();
        const tick = () => {
          if (gen !== this._gen) return resolve();
          if (performance.now() - t0 >= ms) {
            try { resolve(go()); } catch (e) { reject(e); }
            return;
          }
          setTimeout(tick, 20);
        };
        tick();
      });
    }
    if (ev.type === "PASS") {
      const viz = this.viz, ball = viz.ball;
      ball.setOwner(ev.from); // §9: explicit owner at pass start…
      const speedP = ev.speed || viz.speed;
      const throwIt = () => {
        if (gen !== this._gen) throw new Error("cancelled");
        return ball.passTo(ev.to, speedP).then((arrived) => {
          if (!arrived && gen !== this._gen) throw new Error("cancelled");
          return arrived; // …ownership transfers inside passTo on arrival
        });
      };
      // Phase 13D fix A: an established ball thrown to a teammate still in
      // the backcourt would cross the line backward, then chase forward as
      // he runs in — hold the release (bounded, gen-checked, deterministic,
      // no RNG) until the receiver reaches the frontcourt side, then throw.
      // The timeout always throws, so the queue can never stall on it.
      if (!viz.passReleaseHold(ev.from, ev.to)) return throwIt();
      const msP = Math.min(2500, 1400 / Math.max(0.25, speedP));
      return new Promise((resolve, reject) => {
        const t0 = performance.now();
        const tick = () => {
          if (gen !== this._gen) return resolve(false);
          if (!viz.passReleaseHold(ev.from, ev.to) || performance.now() - t0 >= msP) {
            try { resolve(throwIt()); } catch (e) { reject(e); }
            return;
          }
          setTimeout(tick, 30);
        };
        tick();
      });
    }
    if (ev.type === "SHOOT") {
      // Phase 4 §3: result/points/team are INPUT data (ultimately from the
      // sim) — the visualizer presents them, never calculates them.
      // Phase 7: SHOOT shares its arrival core with FREE_THROW (one code
      // path — a free throw must never behave like an ordinary +2/+3).
      return this._execShotLike(ev, gen, { fxType: "SCORE", fxText: `+${ev.points | 0}` });
    }
    // Phase 7: authoritative defensive + charity events. Every marker and
    // result here is INPUT (from the sim via the adapter) — the viz never
    // selects stealers, blockers, or FT outcomes, and never awards stats.
    if (ev.type === "FREE_THROW") {
      return this._execShotLike(ev, gen, { fxType: "FT", fxText: `+${ev.points | 0}` });
    }
    if (ev.type === "TURNOVER") return this._execTurnover(ev, gen);
    if (ev.type === "STEAL") return this._execSteal(ev, gen);
    if (ev.type === "BLOCK") return this._execBlock(ev, gen);
    if (ev.type === "FOUL") return this._execFoul(ev, gen);
    // Phase 12.2: WHISTLE — restrained officiating cue (no referee
    // characters). A brief beat + compact indicator at the ball. Never
    // invents: kind/reason are input from the rules layer.
    // Phase 12.3: the nearest ref runs to the spot and blows it — the cue
    // is anchored at the calling official (Rule 2, Sec V).
    if (ev.type === "WHISTLE") {
      const vizW = this.viz;
      if (gen !== this._gen) throw new Error("cancelled");
      const speedW = ev.speed || vizW.speed;
      const atW = { ...vizW.ball.rendered };
      const refW = vizW.nearestRef ? vizW.nearestRef(atW) : null;
      return this._exec({ type: "WAIT", ms: 300, speed: speedW }, gen).then(() => {
        if (gen !== this._gen) throw new Error("cancelled");
        if (refW && !refW.el.hidden) {
          refW.moveTo(atW, speedW);
          return waitSettled(refW, gen, this).then(() => {
            if (gen !== this._gen) throw new Error("cancelled");
            vizW.showCourtEffect({ type: "WHISTLE", text: ev.text || "WHISTLE", position: { ...refW.rendered }, speed: speedW });
            return { whistle: ev.kind || "whistle", ref: refW.id };
          });
        }
        vizW.showCourtEffect({ type: "WHISTLE", text: ev.text || "WHISTLE", position: atW, speed: speedW });
        return { whistle: ev.kind || "whistle" };
      });
    }
    // Phase 12.2: JUMP_BALL — center-circle procedure (Rule 6 V-VII).
    // Jumpers are INPUT (rules layer picks eligible participants); the ball
    // is tossed, tapped by one jumper after the apex, and secured. Non-
    // jumpers hold outside the circle (their MOVEs arrive as separate
    // PARALLEL beats from the adapter).
    // Phase 12.3: R1 (crew chief) walks to the circle and tosses it — the
    // designated official tosses per Rule 2, Sec II. Ball starts HELD by
    // the ref, then the usual toss/tap/secure runs.
    if (ev.type === "JUMP_BALL") {
      const vizJ = this.viz, ballJ = vizJ.ball;
      const selfQ = this;
      const jA = ev.jumperA || null, jB = ev.jumperB || null, tapM = ev.tapTo || jA || jB;
      if (!jA || !jB || gen !== this._gen) throw new Error("cancelled");
      const speedJ = ev.speed || vizJ.speed;
      const refJ = (vizJ.refs && vizJ.refs[0]) || null;
      jA.moveTo(clampCourt(ev.spotA || { x: 0.47, y: 0.5 }), speedJ);
      jB.moveTo(clampCourt(ev.spotB || { x: 0.53, y: 0.5 }), speedJ);
      if (refJ && !refJ.el.hidden) refJ.moveTo({ x: 0.5, y: 0.5 }, speedJ);
      return waitAllSettled([jA, jB, ...(refJ && !refJ.el.hidden ? [refJ] : [])], gen, this).then(() => {
        if (gen !== this._gen) throw new Error("cancelled");
        // Toss: R1 holds it at the circle, then the ball goes FREE above
        // center, hangs, then the tap winner closes and secures it.
        if (refJ && !refJ.el.hidden) {
          ballJ.setOwner(refJ);
          ballJ.snapTo({ x: refJ.rendered.x, y: refJ.rendered.y });
        }
        ballJ.setOwner(null); ballJ.state = "FREE";
        ballJ.rendered = { x: 0.5, y: 0.5 };
        ballJ.setFree({ x: 0.5, y: 0.5 });
        ballJ.driftTo(clampCourt({ x: 0.5, y: 0.42 }));
        return selfQ._exec({ type: "WAIT", ms: 450, speed: speedJ }, gen);
      }).then(() => {
        if (gen !== this._gen) throw new Error("cancelled");
        if (tapM && !tapM.el.hidden) {
          tapM.moveTo({ ...ballJ.rendered }, speedJ);
          return waitSettled(tapM, gen, selfQ).then(() => {
            if (gen !== selfQ._gen) throw new Error("cancelled");
            return ballJ.pickupBy(tapM, speedJ);
          }).then((res) => {
            if (!res.arrived || gen !== selfQ._gen) throw new Error("cancelled");
            return res;
          });
        }
        return null;
      }).then(() => {
        if (gen !== selfQ._gen) throw new Error("cancelled");
        vizJ.showCourtEffect({ type: "TIP", text: "TIP", position: { x: 0.5, y: 0.5 }, speed: speedJ });
        return { tapped: tapM ? tapM.id : null, ref: refJ && !refJ.el.hidden ? refJ.id : null };
      });
    }
    if (ev.type === "WAIT") {
      const ms = Math.max(30, (ev.ms || 300) / Math.max(0.25, ev.speed || this.viz.speed));
      return new Promise((resolve) => {
        const t0 = performance.now();
        const tick = () => {
          if (gen !== this._gen) return resolve();
          if (performance.now() - t0 >= ms) return resolve();
          setTimeout(tick, 30);
        };
        tick();
      });
    }
    if (ev.type === "REBOUND") {
      // Phase 5 §1: winner/type/possession/stats are INPUT data (ultimately
      // from the sim) — the visualizer presents them, never calculates them.
      return this._execRebound(ev, gen);
    }
    if (ev.type === "POSSESSION_CHANGE") {
      // Phase 5 §11: standalone direction handoff. DREB delegates here
      // after the ball is secured; offensive rebounds never touch it.
      if (gen !== this._gen) throw new Error("cancelled");
      const speed = ev.speed || this.viz.speed;
      const nextAttack = typeof ev.attackLeft === "boolean" ? ev.attackLeft : !this.viz.possession.attackLeft;
      this.viz.setPossession(ev.team, nextAttack);
      this._settleFormation(nextAttack, speed);
      return waitAllSettled(this.viz.markers, gen, this).then(() => {
        if (gen !== this._gen) throw new Error("cancelled");
        return { team: ev.team, attackLeft: nextAttack };
      });
    }
    // Phase 12: SET_POSSESSION flips the metadata WITHOUT moving anyone
    // (transition/inbound openers assign individual runs instead of a
    // block glide). SPREAD settles to the current possession's formation
    // WITHOUT flipping (post-inbound establish, OREB re-organization).
    // POSSESSION_CHANGE above keeps its exact legacy semantics for tests
    // and emergency recovery.
    if (ev.type === "SET_POSSESSION") {
      if (gen !== this._gen) throw new Error("cancelled");
      const nextAttack = typeof ev.attackLeft === "boolean" ? ev.attackLeft : !this.viz.possession.attackLeft;
      this.viz.setPossession(ev.team, nextAttack);
      return { team: ev.team, attackLeft: nextAttack };
    }
    if (ev.type === "SPREAD") {
      if (gen !== this._gen) throw new Error("cancelled");
      const speed = ev.speed || this.viz.speed;
      this._settleFormation(this.viz.possession.attackLeft, speed);
      return waitAllSettled(this.viz.markers, gen, this).then(() => {
        if (gen !== this._gen) throw new Error("cancelled");
        return { team: this.viz.possession.team, attackLeft: this.viz.possession.attackLeft };
      });
    }
    // Phase 12: GATHER — a designated player closes on the LOOSE ball's
    // convergence point (computed at execution time, when the previous
    // beat has fully settled) and secures it via the existing pickup path.
    // Never invents: the marker is input (outlet/gather choice from ids).
    if (ev.type === "GATHER") {
      const viz = this.viz, ball = viz.ball;
      const marker = ev.marker || null;
      if (!marker) return { arrived: false };
      if (gen !== this._gen) throw new Error("cancelled");
      const speed = ev.speed || viz.speed;
      // Phase 13D-b: a teammate already holding it just keeps it — the
      // opener's GATHER used to send a second player over to take the ball
      // off the current holder (handler pre-event, rebounder retained) and
      // hand it straight back, painting up-then-back-then-over before the
      // play even started. The holder keeps it and runs (deterministic,
      // no RNG, no queue-timing change — one fewer trip).
      const heldM = ball.owner;
      if (ball.state === "HELD" && heldM && !heldM.el.hidden && heldM._team === viz.possession.team) {
        return { gatherer: heldM.id };
      }
      const target = ball._freeTarget ? { ...ball._freeTarget } : { ...ball.rendered };
      marker.moveTo(clampCourt(target), speed);
      return waitSettled(marker, gen, this).then(() => {
        if (gen !== this._gen) throw new Error("cancelled");
        return ball.pickupBy(marker, speed);
      }).then((res) => {
        if (!res.arrived || gen !== this._gen) throw new Error("cancelled");
        return { gatherer: marker.id };
      });
    }
    return Promise.resolve(); // unknown event: no-op, never crash (§38)
  }
  // Phase 4 §7 + Phase 7: shared shot-arrival core for SHOOT and
  // FREE_THROW. MADE → effect exactly once on arrival, then the display
  // adopts the authoritative scoreAfter verbatim (never oldScore +
  // points). MISSED → no effect, no score; the ball is FREE near the rim
  // with no owner. Score NEVER updates before the ball arrives.
  async _execShotLike(ev, gen, fx) {
    const ball = this.viz.ball;
    const shooter = ev.shooter;
    const rim = attackRim(ev.attackLeft);
    if (!shooter) return { arrived: false };
    ball.setOwner(shooter);
    this.viz.hlOn(shooter, "is-shooter"); // Phase 8 P2: active shooter
    const speed = ev.speed || this.viz.speed;
    const res = await ball.shootTo(rim, {
      speed,
      result: ev.result,
      points: ev.points,
      missTo: ev.missTo,
    });
    if (!res.arrived || gen !== this._gen) throw new Error("cancelled");
    if (res.made) {
      this.viz.showCourtEffect({ type: fx.fxType, text: fx.fxText, position: rim, speed });
      if (ev.scoreAfter) this.viz.setDisplayScore(ev.scoreAfter.A | 0, ev.scoreAfter.B | 0);
      else if (ev.team) this.viz.score.commit(ev.team, ev.points | 0);
    }
    return res;
  }
  // Phase 7 §5: unforced turnover — no thief, nothing credited. The
  // handler loses it: ball goes FREE at the spot with a short
  // deterministic drift, a visible loose beat, then the TURNOVER effect.
  // The adapter appends the authoritative POSSESSION_CHANGE next; the
  // following group gathers the loose ball. Never invents a recipient.
  // Phase 12.3: whistled violations (ev.signal from the rules layer) go the
  // dead-ball route instead — the nearest ref runs in and signals the call
  // (VIOLATION effect at the ref); the ball stays dead for the throw-in.
  async _execTurnover(ev, gen) {
    const viz = this.viz, ball = viz.ball;
    const handler = ev.handler || null;
    if (gen !== this._gen) throw new Error("cancelled");
    const speed = ev.speed || viz.speed;
    if (ev.signal) {
      if (handler && !handler.el.hidden) ball.setOwner(handler);
      const cur = { ...ball.rendered };
      ball.setFree(cur);
      await this._exec({ type: "WAIT", ms: 320, speed }, gen);
      if (gen !== this._gen) throw new Error("cancelled");
      const ref = viz.nearestRef ? viz.nearestRef(cur) : null;
      if (ref && !ref.el.hidden) {
        ref.moveTo(cur, speed);
        await waitSettled(ref, gen, this);
        if (gen !== this._gen) throw new Error("cancelled");
        viz.showCourtEffect({ type: "VIOLATION", text: ev.signal, position: { ...ref.rendered }, speed });
        return { handler: handler ? handler.id : null, violation: true, ref: ref.id };
      }
      viz.showCourtEffect({ type: "VIOLATION", text: ev.signal, position: cur, speed });
      return { handler: handler ? handler.id : null, violation: true };
    }
    if (handler && !handler.el.hidden) ball.setOwner(handler);
    const cur = { ...ball.rendered };
    ball.setFree(cur);
    ball.driftTo(clampCourt({ x: cur.x + (cur.x < 0.5 ? 0.04 : -0.04), y: cur.y }));
    await this._exec({ type: "WAIT", ms: 380, speed }, gen);
    if (gen !== this._gen) throw new Error("cancelled");
    viz.showCourtEffect({ type: "TURNOVER", text: "TURNOVER", position: { ...ball.rendered }, speed });
    return { handler: handler ? handler.id : null };
  }
  // Phase 7 §2/§3: a REAL steal. The AUTHORITATIVE stealer (input — never
  // the nearest defender) closes on the loose ball and secures it:
  // HELD → FREE at the spot → short loose beat → pickupBy(stealer) over
  // the existing FREE → pickup path → STEAL effect only once possession
  // is visibly secured. Ownership transfers exactly once, on arrival.
  async _execSteal(ev, gen) {
    const viz = this.viz, ball = viz.ball;
    const handler = ev.handler || null, stealer = ev.stealer || null;
    if (!stealer) return { arrived: false };
    if (gen !== this._gen) throw new Error("cancelled");
    const speed = ev.speed || viz.speed;
    if (handler && !handler.el.hidden) ball.setOwner(handler);
    ball.setFree({ ...ball.rendered });
    await this._exec({ type: "WAIT", ms: 260, speed }, gen);
    if (gen !== this._gen) throw new Error("cancelled");
    stealer.moveTo({ ...ball.rendered }, speed);
    await waitSettled(stealer, gen, this);
    if (gen !== this._gen) throw new Error("cancelled");
    const res = await ball.pickupBy(stealer, speed);
    if (!res.arrived || gen !== this._gen) throw new Error("cancelled");
    viz.hlOn(stealer, "is-thief"); // Phase 8 P2: defensive highlight
    viz.showCourtEffect({ type: "STEAL", text: "STEAL", position: { ...ball.rendered }, speed });
    return { stealer: stealer.id };
  }
  // Phase 7 §6/§7: an AUTHORITATIVE block (blocker + result are input —
  // the viz never asks whether the defender was close enough). The
  // shooter releases toward the rim, the blocker closes to a
  // deterministic contest spot on the shot path, the ball deflects
  // before/near the rim and ends FREE with no owner. Never awards
  // possession — the adapter appends the authoritative next step, and the
  // existing REBOUND pipeline handles any real rebound that follows.
  async _execBlock(ev, gen) {
    const viz = this.viz, ball = viz.ball;
    const shooter = ev.shooter || null, blocker = ev.blocker || null;
    if (!shooter || !blocker) return { arrived: false };
    if (gen !== this._gen) throw new Error("cancelled");
    const speed = ev.speed || viz.speed;
    const rim = attackRim(ev.attackLeft);
    if (!shooter.el.hidden) ball.setOwner(shooter);
    const sp = shooter.rendered;
    blocker.moveTo(clampCourt({
      x: rim.x + (sp.x - rim.x) * 0.16,
      y: rim.y + (sp.y - rim.y) * 0.16,
    }), speed);
    const res = await ball.blockTo(rim, { speed, missTo: ev.missTo, blockTo: ev.deflectAt });
    if (!res.arrived || gen !== this._gen) throw new Error("cancelled");
    await waitSettled(blocker, gen, this);
    if (gen !== this._gen) throw new Error("cancelled");
    viz.hlOn(blocker, "is-blocker"); // Phase 8 P2: defensive highlight
    viz.showCourtEffect({ type: "BLOCK", text: "BLOCK", position: { ...ball.rendered }, speed });
    return { blocker: blocker.id, blocked: true };
  }
  // Phase 7 §15: the minimum foul presentation — a brief beat plus a
  // restrained FOUL effect at the fouler (or the ball). No stats, no
  // bonus logic, no foul-outs, no ball change.
  // Phase 12.3: the nearest ref steps to the fouler and makes the call —
  // small FOUL at the fouler plus the big red FOUL! over the calling ref
  // (Rule 2, Sec V: whistle + offender number + foul type to the scorer).
  async _execFoul(ev, gen) {
    const viz = this.viz;
    if (gen !== this._gen) throw new Error("cancelled");
    const speed = ev.speed || viz.speed;
    await this._exec({ type: "WAIT", ms: 420, speed }, gen);
    if (gen !== this._gen) throw new Error("cancelled");
    const at = ev.fouler && !ev.fouler.el.hidden ? { ...ev.fouler.rendered }
      : ev.position ? clampCourt({ ...ev.position })
      : { ...viz.ball.rendered };
    const ref = viz.nearestRef ? viz.nearestRef(at) : null;
    viz.showCourtEffect({ type: "FOUL", text: "FOUL", position: at, speed });
    if (ref && !ref.el.hidden) {
      ref.moveTo(at, speed);
      await waitSettled(ref, gen, this);
      if (gen !== this._gen) throw new Error("cancelled");
      viz.showCourtEffect({ type: "FOUL_BIG", text: "FOUL!", position: { ...ref.rendered }, speed });
      return { fouler: ev.fouler ? ev.fouler.id : null, ref: ref.id };
    }
    return { fouler: ev.fouler ? ev.fouler.id : null };
  }
  // Phase 5 §2–§5: rebound battle presentation. Sequence: nearby markers
  // crash toward the rebound area → ball smoothly picked up by the INPUT
  // winner (FREE → HELD, no teleport) → DREB/OREB effect once secured →
  // OREB keeps possession + direction and settles; DREB delegates to
  // POSSESSION_CHANGE. Marker distance never decides anything: the winner
  // comes only from ev.rebounder / ev.playerId.
  async _execRebound(ev, gen) {
    const viz = this.viz;
    const ball = viz.ball;
    const rebounder = ev.rebounder || (ev.playerId ? viz.markerById(ev.playerId) : null);
    if (!rebounder || !ball) return { arrived: false };
    const speed = ev.speed || viz.speed;
    // §3: explicit position wins, then explicit zone (resolved against the
    // basket the loose ball sits under), else the ball's own FREE spot.
    // This chooses only where the animation happens — never who wins.
    let center;
    if (ev.position) {
      center = clampCourt({ ...ev.position });
    } else if (ev.zone) {
      const nearLeft = ball.rendered.x < 0.5;
      center = zonePos(ev.zone, nearLeft);
    } else {
      center = { ...ball.rendered };
    }
    center = clampCourt(center);
    // §2/§4: winner + 3 nearest others collapse toward the area. Winner's
    // spot hugs the ball; others take deterministic ring offsets (fixed
    // angles/radii, no randomness), then separation so nobody stacks.
    const byDist = viz.markers
      .filter((m) => m !== rebounder)
      .map((m) => ({ m, d: Math.hypot(m.rendered.x - center.x, m.rendered.y - center.y) }))
      .sort((a, b) => a.d - b.d || (a.m.id < b.m.id ? -1 : 1));
    const crashers = [rebounder, ...byDist.slice(0, 3).map((r) => r.m)];
    const spots = separateSpots([
      { x: center.x + 0.012, y: center.y + 0.01 },
      ...crashers.slice(1).map((m, i) => {
        const ang = 0.7 + i * 2.094;
        const r = 0.06 + (i % 2) * 0.012;
        return { x: center.x + Math.cos(ang) * r, y: center.y + Math.sin(ang) * r * 0.85 };
      }),
    ]);
    crashers.forEach((m, i) => m.moveTo(spots[i], speed));
    await waitAllSettled(crashers, gen, this);
    if (gen !== this._gen) throw new Error("cancelled");
    // §5: secure the ball — smooth interpolation, then HELD on the winner.
    const res = await ball.pickupBy(rebounder, speed);
    if (!res.arrived || gen !== this._gen) throw new Error("cancelled");
    viz.hlOn(rebounder, "is-winner"); // Phase 8 P2: rebound emphasis
    // §6: effect only AFTER possession is visually secured (ball HELD).
    const isOff = ev.reboundType === "OFFENSIVE";
    viz.showCourtEffect({
      type: isOff ? "OREB" : "DREB",
      text: isOff ? "OREB" : "DREB",
      position: center,
      speed,
    });
    if (isOff) {
      // §7: same team keeps the ball — direction unchanged, settle around
      // the retained basket. Never touches POSSESSION_CHANGE.
      viz.setPossession(ev.team, viz.possession.attackLeft);
      this._settleFormation(viz.possession.attackLeft, speed);
      await waitAllSettled(viz.markers, gen, this);
      if (gen !== this._gen) throw new Error("cancelled");
      return { winner: rebounder.id, offensive: true };
    }
    // §8/§10/§11: new team owns it — handoff, flip direction, begin
    // resetting toward the opposite half. No fast-break/outlet AI.
    return this._exec({ type: "POSSESSION_CHANGE", team: ev.team, attackLeft: !viz.possession.attackLeft, speed }, gen);
  }
  // Phase 5 §12: settle into sensible formation using the EXISTING
  // infrastructure only — SLOT_ZONES + zonePos + defenderSpot + moveTo.
  // Offense organizes relative to the attacked basket; defense matches up
  // by slot between matchup and rim. Unteamed markers are left alone.
  _settleFormation(attackLeft, speed) {
    const viz = this.viz;
    const rim = attackRim(attackLeft);
    const off = viz.markers.filter((m) => m._team && m._team === viz.possession.team);
    const def = viz.markers.filter((m) => m._team && m._team !== viz.possession.team);
    for (const m of off) {
      const z = m._slot && SLOT_ZONES[m._slot];
      if (z) m.moveTo(zonePos(z, attackLeft), speed);
    }
    def.forEach((m, i) => {
      const mate = off.find((o) => o._slot === m._slot) || off[i % Math.max(1, off.length)];
      const anchor = mate ? mate.logical : zonePos("TOP", attackLeft);
      m.moveTo(defenderSpot(anchor, rim, (i % 2 === 0 ? 1 : -1) * 0.014), speed);
    });
  }
}

function waitSettled(marker, gen, queue) {
  return new Promise((resolve) => {
    const tick = () => {
      if (gen !== queue._gen || marker.settled()) return resolve();
      setTimeout(tick, 30);
    };
    tick();
  });
}

// Phase 5 §4: wait for a group of crashers. Resolves (never hangs) when the
// generation is cancelled, so reset() during a rebound always unwinds.
function waitAllSettled(markers, gen, queue) {
  return Promise.all(markers.map((m) => waitSettled(m, gen, queue)));
}

// Phase 5 §4/§13: enforce aspect-corrected minimum separation between crash
// spots so markers never stack, while keeping the deterministic ring layout
// (fixed angles + radii, no randomness) that reads as a collapse, not a drill.
function separateSpots(spots) {
  const A = 1280 / 691;
  const MIN_D = 0.05;
  for (let pass = 0; pass < 3; pass++) {
    for (let i = 0; i < spots.length; i++) {
      for (let j = i + 1; j < spots.length; j++) {
        let vx = spots[j].x - spots[i].x, vy = (spots[j].y - spots[i].y) * A;
        let L = Math.hypot(vx, vy);
        if (L < 1e-9) { vx = 0.01; vy = 0; L = 0.01; }
        if (L < MIN_D) {
          const push = (MIN_D - L) / 2 / L;
          spots[i] = clampCourt({ x: spots[i].x - vx * push, y: spots[i].y - (vy * push) / A });
          spots[j] = clampCourt({ x: spots[j].x + vx * push, y: spots[j].y + (vy * push) / A });
        }
      }
    }
  }
  return spots;
}

export class CourtVisualizer {
  // Owns the rAF loop (MovementController role until it splits out).
  constructor(el) {
    this.el = el;
    this.markers = [];
    this.refs = []; // Phase 12.3: 3 referee markers (R1/R2/U), never players
    this.ball = null;
    this.queue = new EventQueue(this);
    this.speed = 1; // global viz multiplier (§20; game speed wires in later)
    this.effects = new EffectManager(el); // Phase 4 §12
    this.score = new ScorePresenter(); // Phase 4 §8 (presentation only)
    // Phase 5 §9: explicit possession metadata. Related to ballOwner but
    // NOT collapsed into it: during shots/rebounds ballOwner is null while
    // possessionTeam still describes the possession context.
    this.possession = { team: null, attackLeft: true, flips: 0 };
    this.onPossession = null; // hook for rendering possession state
    // Phase 8: presentation-only selection + label state. dataProvider is
    // injected by the adapter: (markerId) => card | null, built from live
    // sim state only (never fabricated). onSelect is a passive hook.
    this.dataProvider = null;
    this.onSelect = null;
    this.selectedId = null;
    this.panelEl = null;
    this._lastOwner = undefined; // ball-handler ring sync (identity check)
    this._lastLayout = 0; // label layout throttle timestamp
    this._layoutKey = ""; // last laid-out geometry (skip redundant work)
    this.labelLayouts = 0; // read-only metric for tests (runs)
    this.labelSwitches = 0; // read-only metric for tests (anchor changes)
    this._transient = []; // [{ el, cls }] transient highlight registry
    this._raf = 0;
    this._last = 0;
    // Phase 12: emergency-snap accounting. setPosition is instant placement —
    // legal before tip-off, a bug anywhere else. place() counts + logs every
    // post-tip snap in dev so "zero arbitrary teleports" stays verifiable.
    this.snapCount = 0;
    this._live = false; // adapter flips true once opening placement is done
  }
  // Phase 12: counted instant placement (opening formation only in practice).
  // countSnap covers ball recoveries (lineup-change re-home), same rule:
  // legal pre-tip, dev-visible otherwise.
  place(m, p) {
    m.setPosition(p);
    if (this._live) this.countSnap(`marker ${m.id}`);
    return m;
  }
  countSnap(reason) {
    if (!this._live) return;
    this.snapCount++;
    try { console.log(`[SIM→VIZ] visual snap #${this.snapCount} (${reason}) — see drill-down`); } catch {}
  }
  // Phase 13D fix A — over-and-back paint guard (presentation only; the sim
  // stays authoritative). Establishment is a physical fact, recomputed per
  // call (no stored flag to go stale): the ball is HELD by a visible owner
  // of the possession team, settled inside the frontcourt (0.03 margin so
  // line-noise never flickers it). While established, a ball-carrier MOVE
  // whose target lies across midcourt is clamped to the frontcourt side —
  // deterministic, no RNG, no extra beats (queue timing unchanged).
  // Teammates WITHOUT the ball are never constrained (defense may go
  // anywhere; gatherers run to loose balls freely). Forward advances are
  // untouched: the rule only fires when the owner STARTS in the frontcourt.
  carryEstablished(marker) {
    const ball = this.ball;
    if (!ball || ball.state !== "HELD" || !marker || ball.owner !== marker) return false;
    if (!marker || marker.el.hidden || marker._team !== this.possession.team) return false;
    const al = this.possession.attackLeft;
    const x = marker.rendered.x;
    return al ? x < 0.47 : x > 0.53;
  }
  clampCarryTarget(marker, target) {
    if (!target || !this.carryEstablished(marker)) return target;
    const al = this.possession.attackLeft;
    if (al && target.x > 0.5) return { x: 0.47, y: target.y };
    if (!al && target.x < 0.5) return { x: 0.53, y: target.y };
    return target;
  }
  // Same guard for passes: an established ball thrown to a teammate still
  // standing in the backcourt would visibly cross the line backward, then
  // chase forward as he runs in. True while the receiver is across the line.
  passReleaseHold(fromM, toM) {
    const ball = this.ball;
    if (!ball || ball.state !== "HELD" || !fromM || ball.owner !== fromM) return false;
    if (fromM.el.hidden || !toM || toM.el.hidden) return false;
    if (fromM._team !== this.possession.team) return false;
    const al = this.possession.attackLeft;
    const fromFront = al ? fromM.rendered.x < 0.47 : fromM.rendered.x > 0.53;
    if (!fromFront) return false;
    return al ? toM.rendered.x > 0.5 : toM.rendered.x < 0.5;
  }
  // Phase 5 §9/§11: presentation-side possession commit. Counts a flip only
  // when a previously-known team actually changes — setting initial context
  // or re-asserting the same team never counts.
  setPossession(team, attackLeft) {
    const prev = this.possession.team;
    this.possession = {
      team: team || null,
      attackLeft: !!attackLeft,
      flips: this.possession.flips + (prev !== null && team && team !== prev ? 1 : 0),
    };
    if (this.onPossession) this.onPossession({ ...this.possession });
    return { ...this.possession };
  }
  mountCourt(floor) {
    this.el.innerHTML = "";
    const spec = (floor && typeof floor === "object") ? floor : { base: floor || null, logo: null };
    const bg = document.createElement("img");
    bg.className = "court-bg";
    bg.src = spec.base || "src/court/court.jpg";
    bg.alt = "Basketball court";
    bg.draggable = false;
    this.el.appendChild(bg);
    if (spec.logo) {
      const emblem = document.createElement("img");
      emblem.className = "court-floor-logo";
      emblem.src = spec.logo;
      emblem.alt = "";
      emblem.draggable = false;
      this.el.appendChild(emblem);
    }
    // Phase 8 P1: re-run deconfliction on responsive resize (event-driven,
    // not per-frame). The rAF loop covers movement-driven changes.
    try {
      if (this._ro) this._ro.disconnect();
      if (typeof ResizeObserver !== "undefined") {
        this._ro = new ResizeObserver(() => this.layoutLabels(true));
        this._ro.observe(this.el);
      }
    } catch { /* cosmetic only */ }
  }
  addMarker(p, color) {
    const m = new PlayerMarker(p, color);
    // Phase 8 P6: click/tap selects (presentation only — never the sim).
    m.el.addEventListener("click", () => this.select(m.id));
    this.el.appendChild(m.el);
    this.markers.push(m);
    return m;
  }
  // Phase 12.3: referee crew (Rule 2: crew chief + referee + umpire). No
  // selection, no stats, no deconfliction — purely the officiating triangle.
  addRef(tag) {
    const r = new RefMarker(tag);
    this.el.appendChild(r.el);
    this.refs.push(r);
    return r;
  }
  refById(id) {
    return this.refs.find((r) => r.id === id) || null;
  }
  // Nearest official to a spot (the calling ref for fouls/violations).
  nearestRef(pos) {
    let best = null, bd = 1e9;
    for (const r of this.refs) {
      if (r.el.hidden) continue;
      const d = Math.hypot(r.rendered.x - pos.x, r.rendered.y - pos.y);
      if (d < bd) { bd = d; best = r; }
    }
    return best || this.refs[0] || null;
  }
  attachBall() {
    this.ball = new BallVisualizer();
    this.el.appendChild(this.ball.el);
    return this.ball;
  }
  // Phase 4 §12: reusable presentation effect entry point.
  // Phase 4 §8: presentation scoreboard passthroughs.
  showCourtEffect(fx) {
    return this.effects.show({ ...(fx || {}), speed: (fx && fx.speed) || this.speed });
  }
  setDisplayScore(a, b) {
    this.score.setScore(a, b);
  }
  setSpeed(mult) {
    this.speed = Math.max(0.25, mult || 1);
  }
  // Phase 8 P2: transient emphasis (shooter / winner / thief / blocker).
  // Registry-backed so reset/clear/skip can never leak a stale ring.
  // Selection (.selected) and the handler ring (.is-handler) are NOT
  // transient and are never touched here.
  hlOn(marker, cls) {
    if (!marker || !marker.el) return;
    marker.el.classList.add(cls);
    this._transient.push({ el: marker.el, cls });
  }
  hlOff(marker, cls) {
    if (!marker || !marker.el) return;
    marker.el.classList.remove(cls);
    this._transient = this._transient.filter((t) => !(t.el === marker.el && t.cls === cls));
  }
  clearTransient() {
    for (const t of this._transient) {
      try { t.el.classList.remove(t.cls); } catch {}
    }
    this._transient = [];
  }
  // Phase 8 P6: selection. Visual only — never pauses, never alters the
  // sim. Tapping the selected player deselects; tapping another transfers.
  select(id) {
    if (this.selectedId && id === this.selectedId) id = null;
    this.selectedId = id;
    for (const m of this.markers) m.el.classList.toggle("selected", !!id && m.id === id);
    const panel = this.panelEl;
    if (panel) {
      const card = id && this.dataProvider ? this.dataProvider(id) : null;
      if (!card) {
        panel.hidden = true;
      } else {
        panel.hidden = false;
        panel.querySelector(".csel-body").innerHTML = this._cardHTML(card);
      }
    }
    if (this.onSelect) {
      try { this.onSelect(this.selectedId); } catch {}
    }
    return this.selectedId;
  }
  // Compact panel beside/below the court (CSS decides placement). Fields
  // come only from the injected dataProvider (live sim state); anything
  // missing is omitted, never fabricated.
  attachPanel() {
    if (this.panelEl) return this.panelEl;
    const d = document.createElement("div");
    d.className = "csel";
    d.hidden = true;
    d.innerHTML = `<button class="csel-x" aria-label="Deselect player">×</button><div class="csel-body"></div>`;
    this.el.after(d);
    d.querySelector(".csel-x").addEventListener("click", () => this.select(null));
    this.panelEl = d;
    return d;
  }
  _cardHTML(card) {
    const stat = (v, label) => (v === null || v === undefined || v === "" ? "" :
      `<div class="csel-stat"><b>${escHtml(v)}</b><span>${escHtml(label)}</span></div>`);
    return `<div class="csel-head"><span class="csel-name">${escHtml(card.name)}</span>` +
      `<span class="csel-team">${escHtml(card.team || "")}${card.pos ? ` · ${escHtml(card.pos)}` : ""}` +
      `${card.ovr !== null && card.ovr !== undefined ? ` · <span class="csel-ovr">${escHtml(card.ovr)} OVR</span>` : ""}</span></div>` +
      `<div class="csel-grid">` +
      stat(card.pts, "PTS") + stat(card.reb, "REB") + stat(card.ast, "AST") +
      stat(card.fg, "FG") + stat(card.tp, "3PT") + stat(card.pf, "PF") +
      `</div>`;
  }
  // Phase 8 P1: nameplate deconfliction. Deterministic greedy layout over
  // candidate anchors (below/above/left/right, below preferred). Anchors
  // are presentation geometry only — logical positions never move.
  // SATISFICING hysteresis kills jitter: the current anchor is kept
  // whenever it is in-bounds and not actually colliding — a merely-better
  // rival never triggers a switch. Only a genuinely bad anchor (overlap
  // beyond tolerance) is replaced, and then by the least-colliding
  // candidate. Runs throttled (≤ ~4Hz) and only when geometry actually
  // changed — never full-page measurement every frame.
  layoutLabels(force) {
    const now = performance.now();
    if (!force && now - this._lastLayout < 240) return;
    const el = this.el;
    const W = el.clientWidth, H = el.clientHeight;
    if (!W || !H) return;
    let key = `${W}x${H}|`;
    for (const m of this.markers) {
      if (m.el.hidden) continue;
      key += `${m.id}:${m.rendered.x.toFixed(3)},${m.rendered.y.toFixed(3)};`;
    }
    if (this.ball) key += `b:${this.ball.rendered.x.toFixed(3)},${this.ball.rendered.y.toFixed(3)}`;
    if (!force && key === this._layoutKey) return; // nothing moved
    this._lastLayout = now;
    this._layoutKey = key;
    this.labelLayouts++;
    const items = [];
    for (const m of this.markers) {
      if (m.el.hidden) continue;
      const dotEl = m.el.querySelector(".cdot");
      items.push({
        m,
        cx: m.rendered.x * W,
        cy: m.rendered.y * H,
        dr: ((dotEl && dotEl.offsetWidth) || 20) / 2,
        tw: m.tag.offsetWidth || 44,
        th: m.tag.offsetHeight || 16,
      });
    }
    const dotOf = (o) => labRect(o.cx, o.cy, o.dr + 2, o.dr + 2);
    const ballR = this.ball && this.ball.el.offsetWidth
      ? labRect(this.ball.rendered.x * W, this.ball.rendered.y * H,
        this.ball.el.offsetWidth / 2 + 3, this.ball.el.offsetWidth / 2 + 3)
      : null;
    const placed = [];
    for (const it of items) {
      const cands = [
        { a: "b", dx: 0, dy: it.dr + 2 + it.th / 2 },
        { a: "a", dx: 0, dy: -(it.dr + 2 + it.th / 2) },
        { a: "l", dx: -(it.dr + 4 + it.tw / 2), dy: 0 },
        { a: "r", dx: it.dr + 4 + it.tw / 2, dy: 0 },
      ];
      const overlap = (dx, dy) => {
        const r = labRect(it.cx + dx, it.cy + dy, it.tw / 2 + 1, it.th / 2 + 1);
        let ov = 0;
        for (const p of placed) ov += labInter(r, p);
        for (const o of items) {
          if (o === it) continue;
          ov += labInter(r, dotOf(o)) * 2;
        }
        if (ballR) ov += labInter(r, ballR) * 2;
        return { r, ov };
      };
      let best = null;
      for (const c of cands) {
        const { r, ov } = overlap(c.dx, c.dy);
        if (r.x0 < 1 || r.y0 < 1 || r.x1 > W - 1 || r.y1 > H - 1) continue;
        if (!best || ov < best.ov - 1e-9) best = { ...c, ov, r };
      }
      if (!best) best = { a: "b", dx: 0, dy: it.dr + 2 + it.th / 2, ov: Infinity, r: null };
      // Satisficing: keep the current anchor when it is in-bounds and not
      // actually colliding (tolerance = 35% of tag area). A better rival
      // alone never causes a switch — this is what kills flicker at speed.
      const cur = cands.find((c) => c.a === it.m.tagAnchor) || cands[0];
      const curOv = overlap(cur.dx, cur.dy);
      const curIn = curOv.r.x0 >= 1 && curOv.r.y0 >= 1 && curOv.r.x1 <= W - 1 && curOv.r.y1 <= H - 1;
      if (curIn && curOv.ov <= it.tw * it.th * 0.35) {
        best = { ...cur, ov: curOv.ov, r: curOv.r };
      } else if (curIn && best.r && curOv.ov <= best.ov + it.tw * it.th * 0.15) {
        // Genuinely bad, but the "best" rival is not meaningfully better —
        // stay put rather than dither between two colliding spots.
        best = { ...cur, ov: curOv.ov, r: curOv.r };
      }
      if (best.a !== it.m.tagAnchor) this.labelSwitches++;
      it.m.tagAnchor = best.a;
      it.m.tag.style.transform =
        `translate(calc(-50% + ${best.dx.toFixed(1)}px), calc(-50% + ${best.dy.toFixed(1)}px))`;
      placed.push(labRect(it.cx + best.dx, it.cy + best.dy, it.tw / 2 + 1, it.th / 2 + 1));
    }
  }
  start() {
    if (this._raf) return;
    this._last = performance.now();
    const loop = (now) => {
      if (!this._raf) return;
      const dt = Math.min(0.1, (now - this._last) / 1000);
      this._last = now;
      for (const m of this.markers) m.update(now);
      for (const r of this.refs) r.update(now);
      if (this.ball) this.ball.update(dt, now);
      // Phase 8 P2: ball-handler ring follows ownership (identity check —
      // no DOM churn when nothing changed). P1: throttled label layout.
      const oid = this.ball ? this.ball.ownerId() : null;
      if (oid !== this._lastOwner) {
        this._lastOwner = oid;
        for (const m of this.markers) m.el.classList.toggle("is-handler", !!oid && m.id === oid);
      }
      this.layoutLabels(false);
      this._raf = requestAnimationFrame(loop);
    };
    this._raf = requestAnimationFrame(loop);
  }
  stop() {
    cancelAnimationFrame(this._raf);
    this._raf = 0;
  }
  markerById(id) {
    return this.markers.find((m) => m.id === id) || null;
  }
  // §15: safe interruption point for timeouts/quarters/subs/skip (later).
  reset(ownerMarker) {
    this.queue.reset(ownerMarker);
  }
  allSettled() {
    return this.markers.every((m) => m.settled());
  }
  // Phase 12: dev-only choreography snapshot (no DOM overlay — console use).
  // Player state/target/archetype/assignment, ball state, possession,
  // choreography counts, emergency snap count.
  debugInfo() {
    return {
      ball: {
        state: this.ball ? this.ball.state : null,
        owner: this.ball ? this.ball.ownerId() : null,
        at: this.ball ? { ...this.ball.rendered } : null,
      },
      possession: { ...this.possession },
      queue: {
        pending: this.queue ? this.queue.length : 0,
        current: this.queue && this.queue.current ? this.queue.current.type : null,
        gen: this.queue ? this.queue._gen : 0,
      },
      snaps: this.snapCount,
      refs: this.refs.map((r) => ({
        id: r.id, hidden: !!r.el.hidden,
        logical: { ...r.logical }, rendered: { ...r.rendered },
        settled: r.settled(),
      })),
      markers: this.markers.map((m) => ({
        id: m.id, team: m._team, slot: m._slot, hidden: !!m.el.hidden,
        phase: m._vis.phase, role: m._vis.role,
        logical: { ...m.logical }, rendered: { ...m.rendered },
        settled: m.settled(),
      })),
    };
  }
}

// Phase 1 entry (kept stable): blue holds the ball attacking the LEFT basket,
// red matches up defensively. Static — no loop, instant placement.
export async function initStaticCourt(el, sides, floor) {
  if (!el) return null;
  const viz = new CourtVisualizer(el);
  viz.mountCourt(floor || null);
  const nums = await loadNums();
  const bySlot = {};
  for (const side of sides) {
    for (const p of side.five) {
      const slot = p.slot && SLOT_ZONES[p.slot] ? p.slot : "PG";
      const marker = viz.addMarker(p, side.color);
      marker.setNumber(numberFor(p, nums));
      bySlot[`${side.key}:${slot}`] = { marker, player: p, side };
      marker._slot = slot;
    }
  }
  for (const side of sides) {
    if (!side.hasBall) continue;
    for (const p of side.five) {
      const slot = p.slot && SLOT_ZONES[p.slot] ? p.slot : "PG";
      const rec = bySlot[`${side.key}:${slot}`];
      if (rec) rec.marker.setPosition(zonePos(SLOT_ZONES[slot], side.attackLeft));
    }
  }
  let di = 0;
  for (const side of sides) {
    if (side.hasBall) continue;
    const off = sides.find((s) => s.hasBall);
    for (const p of side.five) {
      const slot = p.slot && SLOT_ZONES[p.slot] ? p.slot : "PG";
      const rec = bySlot[`${side.key}:${slot}`];
      const orec = off && bySlot[`${off.key}:${slot}`];
      if (!rec) continue;
      const lateral = (di++ % 2 === 0 ? 1 : -1) * 0.014;
      const spot = orec ? defenderSpot(orec.marker.logical, off.attackLeft ? LEFT_RIM : RIGHT_RIM, lateral) : { x: 0.7, y: 0.5 };
      rec.marker.setPosition(spot);
    }
  }
  const ballSide = sides.find((s) => s.hasBall) || sides[0];
  const handler = ballSide.five.find((p) => p.slot === "PG") || ballSide.five[0];
  const hrec = bySlot[`${ballSide.key}:${handler.slot || "PG"}`];
  const ball = viz.attachBall();
  const bp = hrec
    ? { x: hrec.marker.logical.x + 0.024, y: hrec.marker.logical.y + 0.017 }
    : { x: 0.32, y: 0.52 };
  ball.setOwner(hrec ? hrec.marker : null);
  ball.snapTo(bp);
  return { viz, markers: viz.markers, ball, ballOwner: handler ? handler.id : null };
}
