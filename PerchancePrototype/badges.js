/* Badge engine — computed ON DEMAND for drafted players only (roster room).
   Inspired by the NBA 2K badge system (Bronze → Silver → Gold → Hall of Fame),
   with a custom elite tier: Magical. Tiers: 0 = none, 1 = Bronze, 2 = Silver,
   3 = Gold, 4 = Magical.
   Thresholds are calibrated against the 1980–2026 stint dataset (23,031 rows,
   per-game team stints) so Magical ≈ top ~0.1–0.3% of stints in that skill:
   PTS 30+ (59 stints) · TRB 15+ (37) · AST 11+ (38) · STL 2.8+ (~30) · BLK 3.5+ (44).
   Only inputs: pts, trb, ast, stl, blk, mp, g, gs, age, ps, coarse.
*/

export const TIER_NAMES = ["", "Bronze", "Silver", "Gold", "Magical"];

const BIGS = new Set(["C", "C-F", "F-C"]);
const isGuard = (p) => p.coarse === "G" || p.ps === "PG";

function tierBy(value, [b, s, g, m]) {
  if (value >= m) return 4;
  if (value >= g) return 3;
  if (value >= s) return 2;
  if (value >= b) return 1;
  return 0;
}

export const BADGES = [
  // ---- Finishing ----
  { id: "dominator", name: "Paint Dominator", cat: "Finishing", icon: "🦍",
    desc: "Bully-ball scoring in the paint, Shaq-style.",
    test: (p) => BIGS.has(p.coarse) ? tierBy(p.pts, [11, 16, 21, 26]) : 0 },
  { id: "posterizer", name: "Posterizer", cat: "Finishing", icon: "🛫",
    desc: "Throwing it down over anyone — Vince Carter energy.",
    test: (p) => (["G-F", "F-G", "F", "G"].includes(p.coarse) && (p.stl || 0) >= 1.0)
      ? tierBy(p.pts, [15, 19, 23, 27]) : 0 },
  { id: "masher", name: "Masher", cat: "Finishing", icon: "🚜",
    desc: "Outmuscles defenders at the rim through contact.",
    test: (p) => (BIGS.has(p.coarse) && (p.trb || 0) >= 8) ? tierBy(p.pts, [13, 17, 21, 25]) : 0 },
  // ---- Shooting ----
  { id: "bucket", name: "Bucket Getter", cat: "Shooting", icon: "🧺",
    desc: "Pure scoring volume from anywhere on the floor.",
    test: (p) => tierBy(p.pts, [15, 20, 25, 30]) },
  { id: "middy", name: "Middy Magician", cat: "Shooting", icon: "🎯",
    desc: "MJ-style midrange assassination.",
    test: (p) => (["G", "G-F", "F-G"].includes(p.coarse)) ? tierBy(p.pts, [17, 21, 25, 29]) : 0 },
  { id: "corner", name: "Corner Specialist", cat: "Shooting", icon: "📐",
    desc: "Lives in the corners — role-player sniper profile (efficient modest scorer).",
    test: (p) => (p.gs <= 30 && p.pts >= 8 && p.mp >= 18) ? (p.pts >= 13 ? 2 : 1) : 0 },
  // ---- Playmaking ----
  { id: "dimer", name: "Dimer", cat: "Playmaking", icon: "🎩",
    desc: "Threading dimes — Stockton/Nash vision.",
    test: (p) => tierBy(p.ast, [5, 7, 9, 11]) },
  { id: "general", name: "Floor General", cat: "Playmaking", icon: "🧠",
    desc: "Runs the whole offense as the full-time starting PG.",
    test: (p) => (isGuard(p) && p.gs >= 60) ? tierBy(p.ast, [5.5, 7, 8.5, 10.5]) : 0 },
  { id: "break", name: "Break Starter", cat: "Playmaking", icon: "🚀",
    desc: "Grabs the board and ignites the break the other way.",
    test: (p) => (p.trb >= 7 && p.ast >= 5) ? tierBy(p.trb + p.ast, [12, 14, 17, 20]) : 0 },
  { id: "delivery", name: "Special Delivery", cat: "Playmaking", icon: "📦",
    desc: "Flashy but effective setup man off the bench or wing.",
    test: (p) => (!isGuard(p) && p.ast >= 4) ? tierBy(p.ast, [4, 5.5, 7, 9]) : 0 },
  // ---- Defense ----
  { id: "glove", name: "Glove", cat: "Defense", icon: "🧤",
    desc: "On-ball pickpocket — nothing gets past.",
    test: (p) => tierBy(p.stl, [1.3, 1.8, 2.3, 2.8]) },
  { id: "interceptor", name: "Interceptor", cat: "Defense", icon: "✈️",
    desc: "Jumps passing lanes — Pippen/Kawhi chaos (non-guards).",
    test: (p) => (p.coarse !== "G") ? tierBy(p.stl, [1.0, 1.4, 1.7, 2.0]) : 0 },
  { id: "anchor", name: "Anchor", cat: "Defense", icon: "⚓",
    desc: "Rim protection that warps entire offenses — Hakeem/Mutombo wall.",
    test: (p) => (p.blk >= 1.2 && p.trb >= 8) ? tierBy(p.blk, [1.3, 2, 2.8, 3.5]) : 0 },
  { id: "chasedown", name: "Chase-Down Artist", cat: "Defense", icon: "🏃",
    desc: "LeBron-style weak-side eraser.",
    test: (p) => (["G-F", "F-G", "F"].includes(p.coarse) && p.blk >= 0.6)
      ? tierBy(p.blk + p.stl, [1.6, 2.4, 3.2, 4]) : 0 },
  // ---- Rebounding ----
  { id: "king", name: "Rebound King", cat: "Rebounding", icon: "👑",
    desc: "Owns the glass — Rodman territory.",
    test: (p) => tierBy(p.trb, [8, 10, 12.5, 15]) },
  { id: "beast", name: "Boxout Beast", cat: "Rebounding", icon: "📦",
    desc: "Seals, clears space, keeps possessions alive.",
    test: (p) => (BIGS.has(p.coarse) && p.mp >= 20) ? tierBy(p.trb, [7, 9, 11, 13.5]) : 0 },
  // ---- All-around / hustle / career arcs ----
  { id: "stuffer", name: "Stat Sheet Stuffer", cat: "All-Around", icon: "📊",
    desc: "Fills every column — LeBron/Bird stuff.",
    test: (p) => tierBy(Math.min(p.pts, p.trb, p.ast), [5.5, 6.5, 7.5, 9]) },
  { id: "twoway", name: "Two-Way Star", cat: "All-Around", icon: "⚖️",
    desc: "Gets buckets AND locks up — scoring plus stocks.",
    test: (p) => (p.pts >= 15 && (p.stl + p.blk) >= 1.8)
      ? tierBy(p.pts + (p.stl + p.blk) * 4, [22, 27, 32, 38]) : 0 },
  { id: "ironman", name: "Iron Man", cat: "Hustle", icon: "🦾",
    desc: "Always available — never misses games.",
    test: (p) => (p.g >= 82 ? 3 : p.g >= 79 ? 2 : p.g >= 74 ? 1 : 0) },
  { id: "workhorse", name: "Workhorse", cat: "Hustle", icon: "🐴",
    desc: "Lives on the court — huge minutes nightly.",
    test: (p) => (p.mp >= 39 ? 3 : p.mp >= 36 ? 2 : p.mp >= 33 ? 1 : 0) },
  { id: "prodigy", name: "Prodigy", cat: "Rising", icon: "🌟",
    desc: "Teenage star doing grown-up numbers.",
    test: (p) => (p.age && p.age <= 21) ? tierBy(p.pts, [12, 14.5, 17, 21]) : 0 },
  { id: "ageless", name: "Ageless Wonder", cat: "Legend", icon: "🍷",
    desc: "Old, productive, unbothered — fine wine hoops.",
    test: (p) => (p.age && p.age >= 33 && p.mp >= 26) ? tierBy(p.pts, [12, 14.5, 17, 21]) : 0 },
  { id: "microwave", name: "Microwave", cat: "Hustle", icon: "♨️",
    desc: "Instant offense off the bench — heats up in seconds.",
    test: (p) => (p.gs <= p.g * 0.35 && p.mp >= 18)
      ? (p.pts >= 18 ? 3 : p.pts >= 15 ? 2 : p.pts >= 12 ? 1 : 0) : 0 },
  // ---- Magical-only: extreme historical outliers ----
  { id: "deity", name: "Scoring Deity", cat: "Magical", icon: "🔥",
    desc: "30+ a night. Simply unguardable.",
    test: (p) => (p.pts >= 30 ? 4 : 0) },
  { id: "glassgod", name: "Glass God", cat: "Magical", icon: "🌊",
    desc: "15.5+ boards a night — a one-man tide.",
    test: (p) => (p.trb >= 15.5 ? 4 : 0) },
  { id: "maestro", name: "Maestro", cat: "Magical", icon: "🎼",
    desc: "12+ assists a night — conducts the whole symphony.",
    test: (p) => (p.ast >= 12 ? 4 : 0) },
  { id: "menace", name: "Menace", cat: "Magical", icon: "😤",
    desc: "3.2+ steals a night — passing lanes are a trap.",
    test: (p) => (p.stl >= 3.2 ? 4 : 0) },
  { id: "nofly", name: "No-Fly Zone", cat: "Magical", icon: "🚫",
    desc: "4.5+ blocks a night — the paint is closed airspace.",
    test: (p) => (p.blk >= 4.5 ? 4 : 0) },
];

/** Compute badges for a single drafted player (call only for rostered players). */
export function computeBadges(p) {
  return BADGES
    .map((b) => ({ id: b.id, name: b.name, cat: b.cat, icon: b.icon, desc: b.desc, tier: b.test(p) || 0 }))
    .filter((b) => b.tier > 0)
    .sort((a, b) => b.tier - a.tier)
    .slice(0, 5);
}
