/* Play-by-play engine — pure sim, no DOM.
   simFull(A, B) takes two 5-man lineups (slot order PG..C) and returns a full
   broadcast: events, box scores, quarter scores, winner. Deterministic per call
   (Math.random), ~64 possessions per team over 4x8-minute quarters.
   Live mode: createLive(A,B) + liveNext(S) sims one chunk at a time so a
   broadcast view can coach mid-game. S.coach[abbr] holds mid-game adjustments
   (Phase 11 coaching state — behavior-only, attributes decide results):
     { off, def, pace, featId, focusId, crash, care, hypeLeft }
   Neutral defaults reproduce the classic balance exactly.
   Exposed as window.POEngine for headless balance testing.
   Phase 12.2: additive RULES layer state (S.rules) — team fouls/penalty
   tracking, tip winners + quarter starters per Rule 6 I(a)-(b), shot-clock
   state per Rule 7, ball/flow metadata per Rule 6 II-IV. NO outcome changes:
   no new RNG draws in existing paths, no reclassification of live events. */
import * as Rules from "./rules/index.js";
import { menuForTeam, coverageForTeam, schemeForTeam, pickExoticAdj, staffForTeam } from "./court/team-menus.js";

const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const pick = (arr) => arr[(Math.random() * arr.length) | 0];
const r1 = (a, b) => a + Math.random() * (b - a);

// attribute getter with fallback (missing 2K data -> OVR/position-based estimate)
function ag(p, key, fb) {
  const a = p.attr;
  if (a && a[key] != null && !isNaN(+a[key])) return +a[key];
  return typeof fb === "function" ? fb(p) : fb;
}
const POS5 = ["PG", "SG", "SF", "PF", "C"];
function posIdx(slot) { return POS5.indexOf(slot); }

function prep(pl) {
  // per-player cached tendencies from stats + attributes
  const three = ag(pl, "shot-3pt", (p) => ({ PG: 78, SG: 78, SF: 74, PF: 66, C: 58 }[p.slot] ?? 70) + (p.ovr - 76) * 0.5);
  const mid = ag(pl, "mid-range-shot", () => 68 + (pl.ovr - 76) * 0.6);
  const close = ag(pl, "close-shot", () => 70 + (pl.ovr - 76) * 0.6);
  const layup = ag(pl, "layup", () => 72 + (pl.ovr - 76) * 0.6);
  const dunk = Math.max(ag(pl, "driving-dunk", () => 60), ag(pl, "standing-dunk", () => 55));
  const ft = ag(pl, "free-throw", () => 74);
  const hdl = ag(pl, "ball-handle", () => 70);
  const pass = (ag(pl, "pass-accuracy", () => 70) + ag(pl, "pass-vision", () => 70)) / 2;
  const perimD = ag(pl, "perimeter-defense", () => 70);
  const intD = ag(pl, "interior-defense", () => 68);
  const stl = ag(pl, "steal", () => 68);
  const blk = ag(pl, "block", () => 60);
  const oreb = ag(pl, "offensive-rebound", () => 62);
  const dreb = ag(pl, "defensive-rebound", () => 68);
  const drawF = ag(pl, "draw-foul", () => 65);
  const stam = ag(pl, "stamina", () => 85);
  const usage = ((pl.pts || 0) + (pl.ast || 0) * 2.5) / Math.max(pl.mp || 20, 10);
  return { ...pl, three, mid, close, layup, dunk, ft, hdl, pass, perimD, intD, stl, blk, oreb, dreb, drawF, stam, usage };
}

// ---------- signature calls: the MONSTER SLAM system ----------
const SIG = {
  onealsh01: { dunk: ["MONSTER SLAM!! SHAQ brings the whole basket down!!", "SHAQ detonates the rim — somebody check the stanchion!!"] },
  chamberwi01: { dunk: ["WILT DUNKS IT THROUGH THE FLOOR! The Dipper strikes!", "CHAMBERLAIN with the thunder slam!"] },
  jordami01: { dunk: ["OH! JORDAN with the ROCK-THE-CRADLE!!", "MJ takes flight — POSTER! He hung in the air forever!"], mid: ["Jordan... the fadeaway... GOOD. That's art."] },
  bryanko01: { dunk: ["KOBE with the reverse throwdown!!", "MAMBA! Kobe cock-back slam in traffic!"], mid: ["Kobe, fadeaway over two... GOOD. Mamba mentality."] },
  jamesle01: { dunk: ["LEBRON TOM-A-HAWK! The King reigns!", "James bulldozes baseline and HAMMERS it home!"] },
  abdulka01: { mid: ["The SKYHOOK! Kareem's unstoppable skyhook falls!"] },
  olajuha01: { mid: ["THE DREAM SHAKE! Hakeem spins him into the floor!"] },
  nowitdi01: { mid: ["DIRK, one-legged fadeaway... GOOD! Unblockable!"] },
  curryst01: { three: ["CURRY FROM THE LOGO!! ARE YOU KIDDING?!", "Steph, heat-check from 35 feet... BANG! BANG!"] },
  millerre01: { three: ["REGGIE MILLER! He does the choke sign... wait, no — BANG!"] },
  allenra01: { three: ["RAY ALLEN, corner pocket... JESUS SHUTTLEWORTH!"] },
  lillarda01: { three: ["DAME TIME!! Lillard waves goodbye from DEEP!"] },
  donci01: null, donrilu01: { three: ["LUKA step-back three... GOOD! The magic is real!"] },
  durantke01: { mid: ["Durant rises over everyone... GOOD. Seven feet of buckets."], dunk: ["KD with the silent assassin slam!"] },
  antetgi01: { dunk: ["GIANNIS! THE GREEK FREIGHT TRAIN! Clear the tracks!!", "Antetokounmpo takes TWO steps from half court and DUNKS!"] },
  jokicni01: { mid: ["The SOMBOR SHUFFLE! Jokic one-legger... GOOD!", "Jokic no-look... wait, he SHOT it? GOOD!"] },
  embiijo01: { dunk: ["EMBIID with the two-hand PUNISHMENT!", "JoJo clears space and detonates it!"] },
  moranja01: { dunk: ["JA MORANT! He just ended a career on that poster!!", "Morant rises from the free-throw line... OH MY!"] },
  edwardan01: { dunk: ["ANT-MAN! Edwards with the A-T-T-I-T-U-D-E slam!", "Anthony Edwards just broke the rim AND the internet!"] },
  gilgesh01: { mid: ["SGA glides... the middy is SILK. Good."] },
  cartervi15: null, cartevi01: { dunk: ["VINCE CARTER! HALF-MAN, HALF-AMAZING!!", "VC puts his whole forearm IN THE RIM! It's over!"] },
  wilkido01: { dunk: ["THE HUMAN HIGHLIGHT FILM! Nique destroys the rim!"] },
  ivernal01: { mid: ["Iverson crosses him into another dimension... GOOD!"], dunk: ["AI with the fearless take! He answers!"] },
  mcgratr01: { three: ["T-MAC! 13 in 35... well, just 3. But GOOD!"] },
  wadedw01: { dunk: ["D-WADE! Flash takes flight and slams it!", "Wade posterizes the help defender! This is MY house!"] },
  anthoca01: { mid: ["MELO, jab-step, rise... GOOD. Smooth as silk."] },
  garneke01: { dunk: ["KG with the snarl and the SLAM! ANYTHING IS POSSIBLE!", "Garnett headbutts the stanchion and DUNKS!"] },
  duncati01: { mid: ["Duncan, bank shot... GOOD. Fundamental as ever."] },
  johnsma01: { moment: ["MAGIC with the no-look BEHIND-THE-BACK dime!", "Showtime! Magic threads it through three defenders!"] },
  nashst01: { moment: ["NASH with the impossible angle dime! How did he see that?!"] },
  paulch01: { moment: ["CP3, the Point God, dots the eye of a needle!"] },
  birdla01: { three: ["LARRY LEGEND! The three falls, and he told them it was coming!"] },
  roberda01: null, robinda01: { dunk: ["THE ADMIRAL sets sail — two-hand slam!"] },
  barklch01: { dunk: ["SIR CHARLES! Round Mound of REBOUND... and the putback SLAM!"] },
  malonka01: { dunk: ["THE MAILMAN delivers! Malone hammers it home!"] },
  stockto01: null, stockjo01: { moment: ["STOCKTON to Malone... wait, Stockton kept it?! Crafty!"] },
  paytoga01: { steal: ["THE GLOVE! Payton picks the pocket clean!"] },
  ewingpa01: { dunk: ["EWING rises and PUNISHES the rim! Georgetown grunt and all!"] },
  robinso01: null, drexler01: { dunk: ["CLYDE THE GLIDE! He soared from another area code!"] },
  pippeen01: { dunk: ["PIPPEN with the tomahawk! Scottie says no!"] },
  thomais01: { moment: ["Zeke with the killer crossover... the Bad Boy delivers!"] },
  parish01: null, mchale01: null, mchalke01: { mid: ["McHALE, the torture chamber up-and-under... GOOD!"] },
  ervinju01: null, johnsma02: null,
};

function sigLine(p, kind) {
  const s = SIG[p.id];
  if (s && s[kind] && s[kind].length) return pick(s[kind]);
  return null;
}
function tierVerb(p) {
  if (p.ovr >= 94) return ["with AUTHORITY", "as the crowd loses its mind", "and the arena ERUPTS"];
  if (p.ovr >= 86) return ["with force", "to a roar", "and flexes"];
  return ["and goes back on defense", "through contact", "for the hustle bucket"];
}

// ---------- commentary templates ----------
const T = {
  threeMake: [
    "{s} for three... GOOD! {v}", "{s} pulls from deep... BANG! {v}",
    "{s} launches... GOT IT! The {tm} bench is up! {v}", "{s} heat check... GOOD! He is FEELING it! {v}",
  ],
  threeMiss: ["{s} for three... off the rim.", "{s} launches... no good, {d} contested it well.", "{s} from downtown... bricks it."],
  driveMake: ["{s} blows by {d}... lays it in! {v}", "{s} takes it strong... GOOD off the glass! {v}", "{s} euro-steps through... scores! {v}"],
  dunk: ["{s} RISES AND THROWS IT DOWN! {v}", "{s} with the two-hand hammer! {v}", "{s} posterizes {d}!! {v}"],
  midMake: ["{s} pulls up... GOOD. {v}", "{s} from the elbow... money. {v}", "{s} turnaround... falls! {v}"],
  postMake: ["{s} backs {d} down... GOOD with the hook! {v}", "{s} spins baseline... scores! {v}"],
  miss: ["{s} can't get it to fall.", "{s} misses, {d} with textbook contest.", "{s} off the mark."],
  block: ["REJECTED! {d} sends {s} back to the bench!", "{s} goes up... SWATTED by {d}!", "Not in here! {d} with the denial on {s}!"],
  steal: ["{d} picks {s}'s pocket! Turnover!", "STOLEN by {d}! {s} never saw him!", "{d} jumps the lane — steal!"],
  turnover: ["{s} throws it away!", "{s} loses the handle — turnover!"],
  foul: ["Foul on {d} — {s} to the line.", "{d} hacks {s} — shooting two."],
  and1: ["AND-ONE! {s} scores through {d}!", "Count it AND the foul! {s} flexes on {d}!"],
  charge: ["Offensive foul on {s} — he lowered the shoulder! Charge!", "{s} plows through {d} — that's a charge!"],
  looseD: ["Loose-ball foul on {d} — {s} was held on the glass!", "{d} grabs {s} fighting for the board — loose-ball foul!"],
  looseO: ["Over the back! Loose-ball foul on {s}!", "{s} climbs over {d} — offensive loose-ball foul!"],
  ftMake: ["{s} hits the {n} free throw.", "{s} sinks it."],
  ftMiss: ["{s} misses the {n}.", "{s} clanks the free throw."],
  oreb: ["{s} keeps it alive — offensive board!", "{s} outworks them for the board!"],
  dreb: ["{d} secures the rebound.", "Board by {d}.", "{d} cleans the glass.", "{d} corrals the miss."],
  putback: ["PUTBACK SLAM by {s}!! {v}", "{s} cleans it up! The putback falls! {v}"],
  assist: ["({a} with the dime)", "beautiful feed from {a}", "{a} threaded it"],
  run: ["{tm} is on a {n}-0 RUN! Timeout!", "{tm} is on a {n}-0 RUN — this place is shaking!"],
  lead: ["{tm} takes the lead, {a}-{b}!", "Lead change! {tm} up {a}-{b}!"],
  clutch: ["{s} wants it... GOOD! CLUTCH! {v}", "Ice water! {s} delivers! {v}"],
  buzzer: ["AT THE BUZZER... GOOD!!! {s} beats the horn!", "HE BEAT THE BUZZER! {s}!!!"],
  milestone: ["That's {n} for {s}! He's cooking!", "{s} has {n}! Somebody cool him off!"],
  fastbreak: ["{s} ahead of the pack... EASY two! {v}"],
};
function fill(tpl, o) {
  return tpl.replace(/\{(\w+)\}/g, (_, k) => o[k] ?? "");
}

// Phase 12.3 — live violations (Rules 7 + 10). Unforced turnovers are
// classified deterministically (evCount-gated rotation, ZERO new RNG draws —
// same tov/score/possession outcome as a generic giveaway, same precedent as
// the 12.2 FT-board rotation). ~1/3 of unforced TOs become whistled violations
// with proper spots/procedure; the rest stay generic live-ball giveaways.
// Backcourt-only families (8-sec, over-and-back) are picked only when the
// stoppage context says the offense started in its backcourt (after a made
// basket / period endline inbound). Spot keys match spots.js spotForThrowIn.
const VIOLATIONS = [
  { type: "traveling", signal: "TRAVELING", spot: "traveling", rule: "Rule 10, Sec XIII",
    lines: ["Traveling violation on {s} — turnover!", "{s} shuffles the feet — traveling!"] },
  { type: "eight-second", signal: "8-SECOND VIOLATION", spot: "eight-second", rule: "Rule 10, Sec VIII", backcourt: true,
    lines: ["{s} can't get it across in 8 seconds — violation!", "8-second call on {s} — too slow up the floor!"] },
  { type: "backcourt", signal: "BACKCOURT VIOLATION", spot: "backcourt-violation", rule: "Rule 10, Sec IX", backcourt: true,
    lines: ["{s} takes it back across — over-and-back!", "Backcourt violation on {s}!"] },
  { type: "offensive-three-seconds", signal: "OFFENSIVE 3 SECONDS", spot: "offensive-three-seconds", rule: "Rule 10, Sec I",
    lines: ["3-second violation on {s} — camped in the lane!", "{s} called for 3 seconds in the paint!"] },
  { type: "shot-clock", signal: "SHOT-CLOCK VIOLATION", spot: "shot-clock-violation", rule: "Rule 7, Sec III",
    lines: ["Shot-clock violation — {s} runs out of time!", "{s} can't beat the buzzer — 24-second violation!"] },
  { type: "carrying", signal: "CARRYING", spot: "dribble-violation", rule: "Rule 10, Sec V",
    lines: ["Carrying on {s} — turnover!", "{s} palms it — carrying violation!"] },
];

// Returns a VIOLATIONS entry or null (generic giveaway). Deterministic:
// gated on evCount, rotation via S.violSeq — no Math.random anywhere.
function classifyViolation(S) {
  if ((S.evCount % 3) !== 0) return null;
  const backcourtCtx = !!(S.rules && S.rules.stoppage &&
    (S.rules.stoppage.kind === "made-basket" ||
      (S.rules.stoppage.kind === "violation" &&
        (S.rules.stoppage.reason === "eight-second" || S.rules.stoppage.reason === "backcourt-violation"))));
  for (let k = 0; k < VIOLATIONS.length; k++) {
    const v = VIOLATIONS[(S.violSeq + k) % VIOLATIONS.length];
    if (v.backcourt && !backcourtCtx) continue;
    S.violSeq++;
    return v;
  }
  return null;
}

// ---------- live game state ----------
const QL = ["Q1", "Q2", "Q3", "Q4"];
function blankBoxEntry(p) {
  return { name: p.name, pts: 0, oreb: 0, dreb: 0, ast: 0, stl: 0, blk: 0, tov: 0, pf: 0, fgm: 0, fga: 0, tpm: 0, tpa: 0, ftm: 0, fta: 0 };
}
function neutralCoach() {
  // Phase 11 coaching state (per team, behavior-only — attributes decide results):
  // off: balanced|bombs|paint (shot-distribution philosophy, exclusive)
  // def: balanced|prop|perim (defensive attention, exclusive)
  // pace: slow|normal|fast (possession tempo, offense-side)
  // featId: featured offensive player (usage only, no accuracy bonus)
  // focusId: defensive focus on one opponent (attention + teammate tradeoff)
  // crash/care: situational glass/value-ball levers; hypeLeft: crowd momentum
  // adj: HC exotic adjustment (null | BLITZ | DROP_DEEP | TOP_LOCK |
  //   SWITCH_ALL | ZONE_131 | BOX_AND_1) — CPU-staff only, soft bends.
  // hc: the Head Coach identity (staffForTeam: style/menu/offPhil/pace +
  //   coverage/scheme/ac) — the base every live adjustment starts from.
  //   off/pace are seeded from hc (never a blank slate); featId starts null
  //   (featuring is a live decision, not an identity).
  return { off: "balanced", def: "balanced", pace: "normal",
    featId: null, focusId: null, crash: 0, care: 0, hypeLeft: 0, adj: null, hc: null };
}

function createLive(A, B, opts) {
  opts = opts || {};
  const minutes = opts.minutes || 8;
  const a = { abbr: A.abbr, ps: A.players.map(prep), cur: [] };
  const b = { abbr: B.abbr, ps: B.players.map(prep), cur: [] };
  const box = {};
  for (const t of [a, b]) {
    box[t.abbr] = {};
    for (const p of t.ps) box[t.abbr][p.id] = blankBoxEntry(p);
  }
  const S0 = {
    a, b, box,
    qscore: [[0, 0], [0, 0], [0, 0], [0, 0]],
    score: { [a.abbr]: 0, [b.abbr]: 0 },
    leader: null, runTeam: null, runN: 0, leadChanges: 0, biggest: { t: null, n: 0 },
    evCount: 0, lastEpic: -100, miles: new Set(),
    q: 0, clock: minutes * 60, poss: 0, needQ: false, started: false,
    clock0: minutes * 60, possCap: minutes * 5, rotate: !!opts.rotate,
    phase: "reg", ot: 0, otClock: 0, otPoss: 0, needOT: false,
    finalEmitted: false, done: false, result: null, violSeq: 0,
    coach: { [a.abbr]: neutralCoach(), [b.abbr]: neutralCoach() },
    cpuAbbr: opts.cpu || null, cpuEvalPoss: 0, cpuAdjEv: 0, cpuOffEvalPoss: 0,
    // Phase 12.2 RULES state (additive; never changes outcomes). Team fouls
    // per Rule 12B V(a); tip winners/starters per Rule 6 I(a)-(b); shot-clock
    // per Rule 7; ball/flow per Rule 6 II-IV. Engine records facts here;
    // the adapter/view interpret them through src/rules/* (no engine import
    // cycles: engine imports pure rules only).
    rules: {
      fouls: Rules.newFoulState(),
      shotClock: Rules.newShotClock(Rules.configFor(minutes)),
      ball: "DEAD",
      flow: "PRE_GAME",
      firstPoss: null,      // abbr controlling the opening tip (Rule 6 I(a))
      qStarter: null,       // abbr starting the current quarter (Rule 6 I(b))
      otWinners: {},        // otN -> abbr (each OT starts with a jump)
      stoppage: null,
      whistle: null,
      cfg: Rules.configFor(minutes),
    },
  };
  // Phase 15: every team opens on its Head Coach's gameplan (style-driven
  // phil/pace + full staff identity). Presets (tests) merge on top, and the
  // CPU/user adjust from this base — never from a blank slate.
  for (const ab of [a.abbr, b.abbr]) {
    try {
      const hc = staffForTeam(ab);
      Object.assign(S0.coach[ab], { hc, off: hc.offPhil, pace: hc.pace });
    } catch { /* identity never blocks tip-off */ }
  }
  // Dev/test preset only (never used by shipped UI flows): merge fixed states.
  if (opts.coachPreset) {
    for (const ab of [a.abbr, b.abbr]) {
      if (opts.coachPreset[ab]) Object.assign(S0.coach[ab], opts.coachPreset[ab]);
    }
  }
  return S0;
}

// Phase 12.2 helpers (no RNG, no outcome changes — pure rules bookkeeping).
function qStarterFor(S, q) {
  const A = S.a.abbr, B = S.b.abbr;
  const first = S.rules.firstPoss || A;
  if (q === 0) return first;      // Q1: opening-tip winner (Rule 6 I(a))
  if (q === 3) return first;      // Q4: first-possession team (Rule 6 I(b))
  return first === A ? B : A;     // Q2/Q3: the other team (Rule 6 I(b))
}
function sideTeam(S, abbr) { return S.a.abbr === abbr ? S.a : S.b; }
// Record an already-emitted defensive personal foul in the rules layer.
// Caller already applied the player's pf increment (d.pf++) and the box note;
// this only books the team foul (Rule 12B V(a)) + disqualification flag.
// Penalty is informational here: shooting fouls keep their own FT counts per
// V(a)(6), so no extra FTs are ever added by this bookkeeping.
function rulesBookDefFoul(S, defAbbr, fouler, q, isOT, family) {
  if (fouler && (fouler.pf || 0) >= 6 && !S.rules.fouls.disqualified[fouler.id]) {
    S.rules.fouls.disqualified[fouler.id] = true;
  }
  const qi = isOT ? Math.max(0, S.ot - 1) : q;
  const before = Rules.teamFoulCount(S.rules.fouls, defAbbr, qi, isOT);
  const rec = Rules.recordTeamFoul(S.rules.fouls, defAbbr, qi, isOT, "shooting");
  const need = Rules.penaltyApplies(S.rules.fouls, defAbbr, qi, isOT, { clock: isOT ? S.otClock : S.clock });
  return {
    family, teamFoulN: rec.count,
    penaltyInEffect: before >= (isOT ? 3 : 4),
    penalty: need,
    rule: "Rule 12B, Sec I PENALTIES + Sec V(a)",
  };
}

// Record an offensive personal foul: personal only, NO team foul
// (Rule 12B VII(a)(3)) — just the 6-foul disqualification flag.
function markDisqualified(S, player) {
  if (player && (player.pf || 0) >= 6 && !S.rules.fouls.disqualified[player.id]) {
    S.rules.fouls.disqualified[player.id] = true;
  }
}
// Phase 12.2 chunk bookkeeping (Rule 5 V, Rule 6 IV, Rule 7 IV(d)):
// - OREB retaining possession (no make in chunk) -> shot clock 14, still live.
// - Whistle events (foul/steal/block, no make) -> DEAD + stoppage, clock stops.
// - Made basket -> DEAD until player possession OOB (inbound next), clock stops.
// - EXCEPTION (Rule 9 I, III): a chunk ending on a MISSED final FT that was
//   rebounded (boardMissedFinalFT above) stays LIVE — the rebound continues
//   play, so the generic whistle/made-basket DEAD marking must not clobber it.
// Shared by regulation + OT (same procedures, Rule 5 IV). Never throws.
function rulesBookChunk(S, evs) {
  try {
    const hasOreb = evs.some((e) => e.kind === "oreb");
    const hasMade = evs.some((e) => e.d && e.d.some((dd) => dd[2] && dd[2].fgm === 1));
    if (hasOreb && !hasMade) {
      S.rules.shotClock.remaining = S.rules.cfg.shotClockOREB || 14;
      S.rules.shotClock.lastReset = S.rules.cfg.shotClockOREB || 14;
      S.rules.shotClock.lastReason = "offensive-rebound";
    }
    const ftEvs = evs.filter((e) => e.kind === "ft" || e.kind === "ftmiss");
    const lastFT = ftEvs.length ? ftEvs[ftEvs.length - 1].kind : null;
    const hasReb = evs.some((e) => e.kind === "reb" || e.kind === "oreb");
    if (lastFT === "ftmiss" && hasReb) return; // live rebound off the FT (Rule 9)
    // Phase 13B: non-penalty defensive loose-ball foul — the foul is booked
    // but the offense keeps the ball in-flow (OREB shape, same fiction as
    // every non-scoring OREB in this engine), so the ball stays LIVE.
    const looseLive = evs.find((e) => e.kind === "foul" && e.foulType === "loose-defensive");
    if (looseLive && !ftEvs.length) {
      S.rules.shotClock.remaining = S.rules.cfg.shotClockOREB || 14;
      S.rules.shotClock.lastReset = S.rules.cfg.shotClockOREB || 14;
      S.rules.shotClock.lastReason = "loose-foul-retain";
      S.rules.ball = "LIVE";
      S.rules.flow = "LIVE_BALL";
      S.rules.stoppage = null;
      S.rules.shotClock.running = true;
      return;
    }
    // Phase 12.3: whistled violations (Rule 7/10) — dead ball, throw-in at the
    // rules spot, possession changes, shot clock re-issues 24 (change of
    // possession). Generic giveaways (no violation metadata) stay live.
    const violEv = evs.find((e) => e.kind === "to" && e.violation);
    if (violEv) {
      S.rules.ball = "DEAD";
      S.rules.flow = "DEAD_BALL";
      S.rules.stoppage = { kind: "violation", reason: violEv.violation.spot, rule: violEv.violation.rule };
      S.rules.shotClock.running = false;
      S.rules.shotClock.remaining = S.rules.cfg.shotClock || 24;
      S.rules.shotClock.lastReset = S.rules.cfg.shotClock || 24;
      S.rules.shotClock.lastReason = "violation-" + violEv.violation.type;
    }
    const kinds = evs.map((e) => e.kind).join("+");
    if (/foul|steal|block/.test(kinds) && !/three|score|dunk|epic/.test(kinds)) {
      S.rules.ball = "DEAD";
      S.rules.flow = "DEAD_BALL";
      S.rules.stoppage = { kind: "whistle", reason: kinds, rule: "Rule 5, Sec V(a)" };
      S.rules.shotClock.running = false;
    } else if (/three|score|dunk|epic/.test(kinds)) {
      // Made basket: dead until player possession OOB (Rule 6 IV(a)(3)).
      // (And-one chunks with a missed FT + rebound return early above.)
      S.rules.ball = "DEAD";
      S.rules.flow = "DEAD_BALL";
      S.rules.stoppage = { kind: "made-basket", reason: "throw-in-endline", rule: "Rule 8, Sec III(c)" };
      S.rules.shotClock.running = false;
    }
  } catch { /* bookkeeping never breaks the sim */ }
}

function epicOk(S, outLen) { return (S.evCount + outLen) - S.lastEpic >= 7; }
function markEpic(S, outLen) { S.lastEpic = S.evCount + outLen; }

function note(S, tabbr, pid, delta) {
  const bx = S.box[tabbr][pid];
  for (const k of Object.keys(delta)) bx[k] = (bx[k] || 0) + delta[k];
  return [tabbr, pid, delta]; // UI folds e.d entries into its running box
}

function usable(S, p, q, t, D) {
  let u = p.usage * (1 + q * 0.03);
  if (q >= 3 && p.stam < 78) u *= 0.88;
  if ((p.pf || 0) >= 4) u *= 0.75;
  const myC = S.coach[t.abbr] || {};
  const defC = S.coach[D.abbr] || {};
  if (myC.featId === p.id) u *= 1.9; // featured: involved, attributes still decide
  if (defC.focusId === p.id) u *= 0.55; // defensive focus: denied touches…
  else if (defC.focusId && t.cur.some((x) => x.id === defC.focusId)) u *= 1.12; // …but tilted D frees teammates
  return Math.max(u, 0.05);
}
function wpick(list, w) {
  let s = 0;
  for (const x of w) s += x;
  let r = Math.random() * s;
  for (let i = 0; i < list.length; i++) { r -= w[i]; if (r <= 0) return list[i]; }
  return list[list.length - 1];
}

// ---------- Phase 13B: creation paths (sim-authored shot creation) ----------
// HOW the offense generates this look: pnr | post | screen | drive | iso.
// Personnel reads (handle+pass vs defender, rim size, shooter gravity) pick
// the path; coaching/menu/coverage bend it softly. Attributes still decide
// whether the look goes in. Every shot event carries `creation` so the viz
// stages the matching family instead of guessing from the shot kind.
const CREATIONS = ["pnr", "post", "screen", "drive", "iso"];
function bestPostOf(five) {
  const bigs = five.filter((p) => p.slot === "C" || p.slot === "PF");
  if (!bigs.length) return null;
  return bigs.slice().sort((a, b) => (b.close + b.dunk) - (a.close + a.dunk))[0];
}
function bestShooterOf(five, exclId) {
  const c = five.filter((p) => p.id !== exclId);
  if (!c.length) return null;
  return c.slice().sort((a, b) => b.three - a.three)[0];
}
function bestPasserOf(five, exclId) {
  const c = five.filter((p) => p.id !== exclId);
  if (!c.length) return null;
  return c.slice().sort((a, b) => b.pass - a.pass)[0];
}
function pickCreation(S, O, D, h, offC, defC, clutch) {
  const roller = bestPostOf(O.cur);
  const hasRim = !!(roller && roller.dunk > 68);
  const screenOpt = bestShooterOf(O.cur, h.id);
  const oPhil = offC.off || "balanced";
  const dPhil = defC.def || "balanced";
  let wPnr = ((h.hdl + h.pass) / 200) * (hasRim ? 1.3 : 0.7) + 0.1;
  let wPost = roller ? clamp((roller.close - 58) / 40, 0.08, 0.85) * ((h.slot === "C" || h.slot === "PF") ? 1.25 : 0.8) : 0.04;
  let wScreen = screenOpt ? clamp((screenOpt.three - 58) / 40, 0.08, 0.95) : 0.04;
  let wDrive = (h.hdl + h.layup) / 230 + 0.1;
  let wIso = 0.22 + h.usage * 0.3 + (clutch ? 0.35 : 0);
  // featured/focus bend the path, never the make.
  if (offC.featId) {
    const fp = O.cur.find((p) => p.id === offC.featId);
    if (fp) {
      if (fp.slot === "C" || fp.slot === "PF") { wPost *= 1.7; wPnr *= 1.25; }
      else { wPnr *= 1.35; wDrive *= 1.3; wScreen *= 1.25; wIso *= 1.3; }
    }
  }
  if (defC.focusId) {
    const tp = O.cur.find((p) => p.id === defC.focusId);
    if (tp) {
      if (tp.slot === "C" || tp.slot === "PF") wPost *= 0.55;
      else { wPnr *= 0.7; wDrive *= 0.7; wIso *= 0.65; }
    }
  }
  // philosophy: spacing vs interior pressure.
  if (oPhil === "bombs") { wScreen *= 1.5; wPnr *= 1.25; wDrive *= 1.15; wPost *= 0.55; }
  else if (oPhil === "paint") { wPost *= 1.6; wPnr *= 1.3; wDrive *= 1.1; wScreen *= 0.6; }
  if (dPhil === "prop") { wScreen *= 1.2; }
  else if (dPhil === "perim") { wDrive *= 1.2; wPost *= 1.15; }
  // team menu identity (sim-side, soft): the book's sets bend the path.
  try {
    const m = menuForTeam(O.abbr);
    const has = (arr) => (m.primaries || []).concat(m.counters || []).some((f) => arr.includes(f));
    if (has(["H_PNR", "SIDE_PNR", "SPAIN", "RESCREEN"])) wPnr *= 1.3;
    if (has(["POST_ENTRY", "POST_ISO", "HIGH_LOW", "DUCKIN", "SEAL", "WEDGE", "HORNS"])) wPost *= 1.3;
    if (has(["PINDOWN", "FLARE", "STAGGER", "CURL", "FLOPPY", "HAMMER", "CORNER_RELOC", "POP", "TRAIL", "DELAY"])) wScreen *= 1.3;
    if (has(["DRIVE", "KICK", "EXTRA", "HANDOFF", "SWING", "DELAY"])) wDrive *= 1.2;
  } catch { /* identity never blocks the sim */ }
  // Phase 13C: base scheme bends the path (soft — the offense game-plans
  // around the coverage shell, and switching invites mismatch hunting).
  try {
    const sch = schemeForTeam(D.abbr);
    if (sch === "zone23") { wScreen *= 1.4; wDrive *= 1.2; wPnr *= 0.7; wPost *= 0.55; wIso *= 0.8; }
    else if (sch === "switch") { wIso *= 1.35; wPost *= 1.4; wPnr *= 0.8; }
  } catch { /* scheme never blocks the sim */ }
  // coverage: mild, visual-consistent bends.
  try {
    const cov = coverageForTeam(D.abbr);
    if (cov === "switch") { wIso *= 1.15; wPnr *= 0.9; }
    else if (cov === "drop") { wPost *= 1.1; }
    else if (cov === "hedge") { wScreen *= 0.9; }
    else if (cov === "ice") { wDrive *= 1.1; wPnr *= 0.92; }
  } catch { /* coverage never blocks the sim */ }
  // Phase 14: HC exotic adjustment bends the path (soft, same scale as
  // coverage — attributes still decide; viz sells the look via playbook).
  try {
    const adj = (defC && defC.adj) || null;
    if (adj === "BLITZ") { wPnr *= 0.85; wScreen *= 1.1; wDrive *= 1.1; }
    else if (adj === "DROP_DEEP") { wScreen *= 1.2; wPost *= 1.1; wPnr *= 0.9; }
    else if (adj === "TOP_LOCK") { wScreen *= 0.85; wDrive *= 1.15; wPost *= 1.1; }
    else if (adj === "SWITCH_ALL") { wIso *= 1.2; wPost *= 1.15; wPnr *= 0.85; }
    else if (adj === "ZONE_131") { wScreen *= 1.25; wDrive *= 1.15; wPnr *= 0.75; wPost *= 0.7; }
    else if (adj === "BOX_AND_1") { wIso *= 0.85; wScreen *= 1.1; wDrive *= 1.1; }
  } catch { /* adj never blocks the sim */ }
  const cands = ["pnr", "post", "screen", "drive", "iso"];
  const ws = [wPnr, wPost, wScreen, wDrive, wIso].map((w) => Math.max(w, 0.03));
  return { creation: wpick(cands, ws), roller, screenOpt };
}

// Resolve shooter + shot type + assister from the creation. Returns
// { s, type, assister } — assister may be null (unassisted look).
function resolveLook(S, O, h, creation, roller, screenOpt, offC, clutch, defC, scheme) {
  const mates = O.cur.filter((x) => x.id !== h.id);
  const featShoot = (p) => (offC.featId === p.id ? 25 : 0);
  // Focus is the DEFENSE's setting (defC): the offense's own focusId is its
  // defensive attention for the other end, so reading it here never fires.
  const defFocus = defC && defC.focusId;
  const notFocus = (p) => (defFocus && defFocus === p.id) ? -1000 : 0;
  // Philosophy bends the creation-conditioned TYPE mix (behavior only — makeP
  // below never reads oPhil, so threes move share, never accuracy). Overhelp
  // (prop) concedes the arc: kick-out threes rise against it, same tradeoff
  // the classic coached mix applies to isos below (wThree *= 1.25). Phase 13C:
  // a 2-3 zone is attacked over the top (kick-out threes up, roller dives
  // down into the packed paint).
  const oPhil = (offC && offC.off) || "balanced";
  const dPhil = (defC && defC.def) || "balanced";
  const propT = dPhil === "prop" ? 0.06 : 0;
  const zoneT = scheme === "zone23" ? 0.08 : 0;
  // Phase 14: exotic arc concession (same scale as prop/zone — share only).
  const adjX = (defC && defC.adj) || null;
  const adjT = adjX === "DROP_DEEP" || adjX === "ZONE_131" ? 0.04 : adjX === "BOX_AND_1" ? 0.02 : 0;
  // Featured handler finishes more of his own creations (usage, not accuracy:
  // makeP below never reads featId). Without this, the featId path bend in
  // pickCreation just redistributes his extra handling to the roller/shooters.
  const isFeat = !!(offC && offC.featId && offC.featId === h.id);
  if (creation === "pnr") {
    const rollerDenied = !!(defFocus && roller && defFocus === roller.id);
    const rollerRoute = (isFeat ? 0.25 : rollerDenied ? 0.22 : 0.45) * (scheme === "zone23" ? 0.7 : 1) * (adjX === "BLITZ" ? 0.8 : adjX === "DROP_DEEP" ? 1.1 : 1);
    if (roller && roller.id !== h.id && Math.random() < rollerRoute) {
      const type = Math.random() < 0.8 ? "rim" : "mid";
      return { s: roller, type, assister: h, assistP: 0.8 };
    }
    const r = Math.random();
    const pThree = (oPhil === "bombs" ? 0.58 : oPhil === "paint" ? 0.32 : 0.45) + propT + zoneT + adjT;
    const type = r < pThree ? "three" : r < pThree + 0.40 ? "rim" : "mid";
    return { s: h, type, assister: null, assistP: 0.25 };
  }
  if (creation === "post") {
    const bigs = O.cur.filter((p) => p.slot === "C" || p.slot === "PF")
      .map((p) => ({ p, sc: p.close + p.dunk + featShoot(p) + notFocus(p) }))
      .sort((a, b) => b.sc - a.sc);
    const s = (bigs[0] && bigs[0].sc > -500 && bigs[0].p) || h;
    const entry = (s.id !== h.id) ? h : bestPasserOf(O.cur, s.id);
    const type = Math.random() < 0.75 ? "post" : "rim";
    return { s, type, assister: entry && entry.id !== s.id ? entry : null, assistP: 0.45 };
  }
  if (creation === "screen") {
    const cands = O.cur.filter((p) => p.slot !== "C" || p.three > 72)
      .map((p) => ({ p, sc: p.three + featShoot(p) + notFocus(p) }))
      .sort((a, b) => b.sc - a.sc);
    const s = (cands[0] && cands[0].sc > -500 && cands[0].p) || h;
    const passer = (s.id !== h.id) ? h : bestPasserOf(O.cur, s.id);
    const pScr = (oPhil === "bombs" ? 0.80 : oPhil === "paint" ? 0.50 : 0.65) + propT + zoneT + adjT;
    const type = s.three >= 74 ? (Math.random() < pScr ? "three" : "mid") : "mid";
    return { s, type, assister: passer && passer.id !== s.id ? passer : null, assistP: 0.8 };
  }
  if (creation === "drive") {
    const pKick = ((oPhil === "bombs" ? 0.45 : oPhil === "paint" ? 0.28 : 0.35) + propT) * (isFeat ? 0.55 : 1);
    if (Math.random() < pKick) {
      const cands = mates
        .map((p) => ({ p, sc: p.three + featShoot(p) + notFocus(p) }))
        .sort((a, b) => b.sc - a.sc);
      const s = (cands[0] && cands[0].sc > -500 && cands[0].p) || h;
      if (s.id !== h.id) {
        const pKickThree = (oPhil === "bombs" ? 0.68 : oPhil === "paint" ? 0.42 : 0.55) + propT + zoneT + adjT;
        const type = Math.random() < pKickThree ? "three" : "mid";
        return { s, type, assister: h, assistP: 1.0 };
      }
    }
    const pRim = oPhil === "paint" ? 0.85 : oPhil === "bombs" ? 0.68 : 0.75;
    return { s: h, type: Math.random() < pRim ? "rim" : "mid", assister: null, assistP: 0.2 };
  }
  // iso: handler creates his own — keep the classic type mix (coached).
  return { s: h, type: null, assister: null, assistP: 0.15 };
}

// ---------- rotation: who is on the floor ----------
function bySlot(arr) { return [...arr].sort((x, y) => posIdx(x.slot) - posIdx(y.slot)); }
function matchFor(five, slot) {
  const ex = five.find((p) => p.slot === slot);
  if (ex) return ex;
  const i = posIdx(slot);
  return five[Math.min(Math.max(i, 0), five.length - 1)] || five[2] || five[0];
}
function rimFor(five) {
  return five.find((p) => p.slot === "C") || five.find((p) => p.slot === "PF") || five[five.length - 1];
}
function setUnits(S) {
  // starters (first 5) take Q1/Q3, bench (rest) takes Q2/Q4; no rotation = all 5
  for (const t of [S.a, S.b]) {
    if (!S.rotate || t.ps.length <= 5 || S.q === 0 || S.q === 2) t.cur = bySlot(t.ps.slice(0, 5));
    else t.cur = bySlot(t.ps.slice(5, 10).length ? t.ps.slice(5, 10) : t.ps.slice(0, 5));
  }
}
function setOTUnits(S) {
  // best five by (points tonight + a dash of overall) for the extra period
  for (const t of [S.a, S.b]) {
    const sc = (p) => S.box[t.abbr][p.id].pts + p.ovr * 0.1;
    t.cur = bySlot([...t.ps].sort((x, y) => sc(y) - sc(x)).slice(0, 5));
  }
}

function pushOut(S, out, e) {
  out.push(e);
  S.evCount++;
  if (e.kind === "epic") S.lastEpic = S.evCount;
}

function shootFT(S, out, p, t, n, q, clock) {
  let lastMk = true;
  for (let i = 0; i < n; i++) {
    const mk = Math.random() < clamp(p.ft / 100 * 0.98 + r1(-0.03, 0.03), 0.4, 0.97);
    lastMk = mk;
    const fd = { fta: 1, ftm: 0, pts: 0 };
    if (mk) { fd.ftm = 1; fd.pts = 1; S.score[t.abbr]++; S.qscore[q][t === S.a ? 0 : 1]++; }
    const e = { q, clock, kind: mk ? "ft" : "ftmiss", d: [note(S, t.abbr, p.id, fd)], text: fill(pick(mk ? T.ftMake : T.ftMiss), { s: p.name, n: i === 0 ? "first" : "second" }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] };
    if (mk) { e.star = p.name; e.tabbr = t.abbr; }
    pushOut(S, out, e);
  }
  return lastMk; // final-attempt result drives the Rule 9 III continuation
}

// Phase 12.2: a missed FINAL free throw remains live and is rebounded
// (Rule 9 I, III) — defense boards, ball stays live, no whistle stoppage.
// Mirrors the FG-miss DREB path; there is no OREB putback here — the next
// possession starts fresh. Returns true when a rebound was issued.
function boardMissedFinalFT(S, out, emit, O, D, q, clock) {
  const dBest = [...D.cur].sort((x, y) => y.dreb - x.dreb)[0] || D.cur[0];
  if (!dBest) return false;
  // Deterministic rotation through the board-crash lines (no RNG draw):
  // this keeps the shared Math.random stream — and every downstream sim
  // outcome — bit-identical to before this rebound was credited.
  const line = T.dreb[S.evCount % T.dreb.length];
  emit({ q, clock, kind: "reb", d: [note(S, D.abbr, dBest.id, { dreb: 1 })], text: fill(line, { d: dBest.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
  S.rules.ball = "LIVE";
  S.rules.flow = "LIVE_BALL";
  S.rules.stoppage = null;
  S.rules.shotClock.remaining = S.rules.cfg.shotClock || 24;
  S.rules.shotClock.running = true;
  S.rules.shotClock.lastReset = S.rules.cfg.shotClock || 24;
  S.rules.shotClock.lastReason = "change-of-possession";
  return true;
}

function scoreCheck(S, out, t, q, clock) {
  const me = S.score[t.abbr], opp = S.score[t === S.a ? S.b.abbr : S.a.abbr];
  if (S.runTeam === t.abbr) S.runN++;
  else { S.runTeam = t.abbr; S.runN = 1; }
  if (S.runN === 8) {
    pushOut(S, out, { q, clock, kind: "run", text: fill(pick(T.run), { tm: t.abbr, n: 8 }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
  }
  if (me > opp && S.leader !== t.abbr && (S.score[S.a.abbr] + S.score[S.b.abbr]) > 12) {
    if (S.leader !== null) {
      S.leadChanges++;
      pushOut(S, out, { q, clock, kind: "lead", text: fill(pick(T.lead), { tm: t.abbr, a: Math.max(me, opp), b: Math.min(me, opp) }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
    }
    S.leader = t.abbr;
  }
  const d = Math.abs(me - opp);
  if (d > S.biggest.n) S.biggest = { t: me > opp ? t.abbr : (t === S.a ? S.b.abbr : S.a.abbr), n: d };
}

function addScore(S, out, p, t, pts, q, type, d, match, clutch, clock, assist, creation) {
  const bx = S.box[t.abbr][p.id]; // live ref for the milestone check below
  S.score[t.abbr] += pts;
  S.qscore[q][t === S.a ? 0 : 1] += pts;
  // Phase 13B: the assister is authored by the creation path (resolveLook),
  // never re-rolled here. A null assist is a genuine unassisted look.
  const assMate = assist || null;
  const assLine = assMate ? " " + fill(pick(T.assist), { a: assMate.name }) : "";
  const mkd = () => {
    const arr = [note(S, t.abbr, p.id, { fgm: 1, fga: 1, pts, tpa: type === "three" ? 1 : 0, tpm: type === "three" ? 1 : 0 })];
    if (assMate) arr.push(note(S, t.abbr, assMate.id, { ast: 1 }));
    return arr;
  };
  const mk = (kind, text) => {
    const e = { q, clock, kind, d: mkd(), text, a: S.score[S.a.abbr], b: S.score[S.b.abbr], star: p.name, tabbr: t.abbr };
    if (creation) e.creation = creation;
    pushOut(S, out, e);
  };
  const tm = t.abbr, opp = t === S.a ? S.b.abbr : S.a.abbr;
  const sc = `${tm} ${S.score[tm]} — ${S.score[opp]} ${opp}`;
  if (type === "three") {
    const sig = sigLine(p, "three");
    const buz = clock <= 2;
    if (sig && epicOk(S, out.length) && Math.random() < 0.6) { markEpic(S, out.length); mk("epic", `${sig} (${sc})`); }
    else {
      const line = clutch && Math.abs(S.score[S.a.abbr] - S.score[S.b.abbr]) <= 8
        ? fill(pick(T.clutch), { s: p.name, v: pick(tierVerb(p)) })
        : fill(pick(T.threeMake), { s: p.name, v: pick(tierVerb(p)), tm: t.abbr });
      mk(buz ? "epic" : "three", `${buz ? "AT THE BUZZER... " : ""}${line}${assLine} (${sc})`);
    }
  } else if (type === "rim" && p.dunk > 80 && Math.random() < 0.55) {
    const sig = sigLine(p, "dunk");
    if (sig && epicOk(S, out.length)) { markEpic(S, out.length); mk("epic", `${sig} (${sc})`); }
    else mk("dunk", `${fill(pick(T.dunk), { s: p.name, d: d ? d.name : "the help", v: pick(tierVerb(p)) })}${assLine} (${sc})`);
  } else if (type === "mid" || type === "post") {
    const sig = sigLine(p, type);
    if (sig && epicOk(S, out.length) && Math.random() < 0.5) { markEpic(S, out.length); mk("epic", `${sig} (${sc})`); }
    else {
      const line = clutch && Math.abs(S.score[S.a.abbr] - S.score[S.b.abbr]) <= 8
        ? fill(pick(T.clutch), { s: p.name, v: pick(tierVerb(p)) })
        : fill(pick(type === "post" ? T.postMake : T.midMake), { s: p.name, v: pick(tierVerb(p)) });
      mk(clock <= 2 ? "epic" : "score", `${clock <= 2 ? "AT THE BUZZER... " : ""}${line}${assLine} (${sc})`);
    }
  } else {
    const line = clutch && Math.abs(S.score[S.a.abbr] - S.score[S.b.abbr]) <= 8
      ? fill(pick(T.clutch), { s: p.name, v: pick(tierVerb(p)) })
      : fill(pick(T.driveMake), { s: p.name, v: pick(tierVerb(p)) });
    mk(clock <= 2 ? "epic" : "score", `${clock <= 2 ? "AT THE BUZZER... " : ""}${line}${assLine} (${sc})`);
  }
  for (const ms of [20, 30, 40, 50]) {
    if (bx.pts >= ms && !S.miles.has(p.id + ms)) {
      S.miles.add(p.id + ms);
      pushOut(S, out, { q, clock, kind: "moment", text: fill(pick(T.milestone), { s: p.name, n: ms }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
    }
  }
}

function possession(S, O, D, q, clock) {
  const out = [];
  const emit = (e) => pushOut(S, out, e);
  const margin = S.score[O.abbr] - S.score[D.abbr];
  const clutch = q === 3 && clock <= 100 && Math.abs(S.score[O.abbr] - S.score[D.abbr]) <= 8;
  // Phase 14: CPU staff ticks the exotic drawer between quarter-break answers
  // (deterministic, capped, box-score only — never blocks the sim).
  try { cpuStaffTick(S, D.abbr); } catch { /* staff never blocks the sim */ }
  const offC = S.coach[O.abbr] || {};
  const defC = S.coach[D.abbr] || {};
  const adj0 = defC.adj || null;
  // Phase 13C: base defensive scheme identity (man | zone23 | switch).
  // Hash-stable per team; soft bends only, same discipline as menus.
  let scheme = "man";
  try { scheme = schemeForTeam(D.abbr) || "man"; } catch { scheme = "man"; }
  let handler;
  if (clutch) {
    const best = [...O.cur].sort((x, y) => y.ovr - x.ovr)[0];
    handler = Math.random() < 0.55 ? best : wpick(O.cur, O.cur.map((p) => usable(S, p, q, O, D)));
  } else {
    handler = wpick(O.cur, O.cur.map((p) => usable(S, p, q, O, D)));
  }
  const match = matchFor(D.cur, handler.slot); // same-slot defender
  const rimProt = rimFor(D.cur);
  const h = handler;
  const d = match;
  let rookieVar = (h.g || 82) < 25 ? 0.03 : 0; // re-set per-shooter after resolveLook

  // turnover? (scheme pressure + attention, never a flat team buff)
  const dScheme0 = defC.def || "balanced";
  // Phase 13C: zone clogs passing lanes, switching pressure disrupts rhythm.
  // Phase 14: exotic lane pressure (same scale — BLITZ traps, TOP_LOCK denies).
  const schemeTo = scheme === "zone23" ? 0.005 : scheme === "switch" ? 0.003 : 0;
  const adjTo = adj0 === "BLITZ" ? 0.006 : adj0 === "TOP_LOCK" ? 0.004 : adj0 === "SWITCH_ALL" ? 0.003 : adj0 === "ZONE_131" ? 0.002 : adj0 === "DROP_DEEP" ? -0.002 : 0;
  const toP = clamp(0.15 + (d.stl - h.hdl) * 0.0012 + r1(-0.01, 0.01)
    + (defC.focusId === h.id ? 0.02 : 0) + (dScheme0 === "perim" ? 0.008 : 0) + schemeTo + adjTo - (offC.care ? 0.035 : 0), 0.06, 0.22);
  if (Math.random() < toP) {
    if (Math.random() < 0.55) {
      emit({ q, clock, kind: "steal", d: [note(S, O.abbr, h.id, { tov: 1 }), note(S, D.abbr, d.id, { stl: 1 })], text: fill(pick(T.steal), { s: h.name, d: d.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
      if (SIG[d.id] && SIG[d.id].steal) emit({ q, clock, kind: "moment", text: pick(SIG[d.id].steal), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
    } else {
      // Phase 12.3: live violations (Rules 7/10) — deterministic classification
      // (see classifyViolation): whistled violations carry full procedure
      // metadata; generic giveaways stay live-ball. Same tov, same outcome.
      const v = classifyViolation(S);
      if (v) {
        emit({ q, clock, kind: "to", d: [note(S, O.abbr, h.id, { tov: 1 })], text: fill(pick(v.lines), { s: h.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr],
          violation: { type: v.type, signal: v.signal, spot: v.spot, rule: v.rule } });
      } else {
        emit({ q, clock, kind: "to", d: [note(S, O.abbr, h.id, { tov: 1 })], text: fill(pick(T.turnover), { s: h.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
      }
    }
    decayHype(S, O, D);
    return out;
  }

  // Phase 13B: shot creation — HOW the look is generated (personnel reads,
  // bent softly by philosophy/menu/coverage; attributes decide the make).
  // The creation authors the shooter, the shot type mix, and the assister,
  // and rides every shot event so the viz stages the matching family.
  const { creation, roller } = pickCreation(S, O, D, h, offC, defC, clutch);
  let look = resolveLook(S, O, h, creation, roller, null, offC, clutch, defC, scheme);
  let s = look.s, assister = null;
  const oPhil = offC.off || "balanced";
  const dPhil = defC.def || "balanced";
  // iso keeps the classic coached type mix (handler creates his own).
  let type = look.type;
  if (!type) {
    const lockAdj = clamp((d.perimD - 78) * 0.0012, -0.02, 0.035);
    let wThree = clamp((s.three - 58) / 70, 0.03, 0.55) - lockAdj;
    if (s.dunk > 82 && s.three < 75) wThree *= 0.15; // dunkers don't bomb threes
    let wRim = s.slot === "C" || s.slot === "PF" ? 0.34 + s.dunk * 0.002 : 0.22 + s.layup * 0.0012;
    let wPost = (s.slot === "C" || s.slot === "PF") && s.close > 72 ? 0.16 : 0.03;
    let wMid = 0.20;
    if (oPhil === "bombs") { wThree *= 1.8; wRim *= 0.75; wPost *= 0.7; } // spacing + variance
    else if (oPhil === "paint") { wRim *= 1.7; wPost *= 1.5; wThree *= 0.55; } // interior pressure, congested arc
    if (dPhil === "prop") { wThree *= 1.25; } // overhelp concedes the arc (visible tradeoff)
    else if (dPhil === "perim") { wRim *= 1.2; wPost *= 1.1; } // chase concedes the lane
    if (scheme === "zone23") { wThree *= 1.15; wRim *= 0.9; } // zone packs the paint, concedes the arc
    // Phase 14: exotic iso answers (same scale — share only, never accuracy).
    if (adj0 === "ZONE_131" || adj0 === "DROP_DEEP") { wThree *= 1.12; wRim *= 0.92; }
    else if (adj0 === "BLITZ") { wRim *= 1.1; wThree *= 0.95; }
    else if (adj0 === "TOP_LOCK") { wThree *= 0.9; wRim *= 1.08; }
    const tot = wThree + wRim + wPost + wMid;
    wThree /= tot; wRim /= tot; wPost /= tot; wMid /= tot;
    const roll = Math.random();
    type = roll < wThree ? "three" : roll < wThree + wRim ? "rim" : roll < wThree + wRim + wPost ? "post" : "mid";
  }
  const ds0 = matchFor(D.cur, s.slot); // shooter's defender (may differ from handler's)
  // Phase 13C: switching defenses cross-match on a deterministic rotation
  // (evCount-gated, zero new RNG draws — same precedent as 12.3 violations).
  // The offense hunts the resulting size mismatch.
  let ds = ds0, mismatched = false;
  // Phase 14: SWITCH_ALL cross-matches twice as often (evCount-gated %2).
  const wantSwitch = (scheme === "switch" && (S.evCount % 3) === 0) || (adj0 === "SWITCH_ALL" && (S.evCount % 2) === 0);
  if (wantSwitch && D.cur.length > 1) {
    const si = posIdx(s.slot);
    let far = null, farGap = 1;
    for (const c of D.cur) {
      const ci = posIdx(c.slot);
      if (ci < 0 || si < 0) continue;
      const gap = Math.abs(ci - si);
      if (gap > farGap) { farGap = gap; far = c; }
    }
    if (far && far.id !== ds0.id) { ds = far; mismatched = true; }
  }
  const pts = type === "three" ? 3 : 2;
  rookieVar = (s.g || 82) < 25 ? 0.03 : 0;
  // assist roll per creation (screen/kick finishes are usually fed; isos aren't).
  if (look.assister && Math.random() < look.assistP) assister = look.assister;
  else if (!look.assister && Math.random() < look.assistP) {
    const cand = bestPasserOf(O.cur, s.id);
    if (cand) assister = cand;
  }

  // charge? a rim-driving ballhandler can lower the shoulder instead.
  // Offensive foul: personal + turnover on the handler, NO team foul
  // (Rule 12B VII(a)(3)), ball to the defense at the sideline (VII(a)(4)).
  if (s.id === h.id && type === "rim" && (creation === "drive" || creation === "pnr")) {
    const chargeP = clamp(0.035 + (ds.intD - h.hdl) * 0.0004 - (offC.care ? 0.012 : 0), 0.01, 0.07);
    if (Math.random() < chargeP) {
      h.pf = (h.pf || 0) + 1;
      markDisqualified(S, h);
      emit({ q, clock, kind: "foul", d: [note(S, O.abbr, h.id, { pf: 1, tov: 1 })], text: fill(pick(T.charge), { s: h.name, d: ds.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr],
        foulType: "offensive", teamFoulN: null, penaltyInEffect: false, rule: "Rule 12B, Sec VII(a)" });
      decayHype(S, O, D);
      return out;
    }
  }

  // shooting foul before the shot?
  const foulP = (type === "rim" ? 0.085 : 0.035) + (s.drawF - 70) * 0.0006 - (offC.care ? 0.01 : 0);
  if (Math.random() < foulP) {
    ds.pf = (ds.pf || 0) + 1;
    // Phase 12.2: book the defensive personal foul (team foul + penalty flag,
    // informational — FT count unchanged per Rule 12B V(a)(6)).
    const rb = rulesBookDefFoul(S, D.abbr, ds, q, S.phase === "ot", "shooting");
    emit({ q, clock, kind: "foul", d: [note(S, D.abbr, ds.id, { pf: 1 })], text: fill(pick(T.foul), { s: s.name, d: ds.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr], foulType: "shooting", teamFoulN: rb.teamFoulN, penaltyInEffect: rb.penaltyInEffect, rule: rb.rule });
    const finalMade = shootFT(S, out, s, O, pts === 3 ? 3 : 2, q, clock);
    if (!finalMade) boardMissedFinalFT(S, out, emit, O, D, q, clock);
    scoreCheck(S, out, O, q, clock);
    decayHype(S, O, D);
    return out;
  }

  // contest (scheme attention shifts make-rates a little; no flat buffs)
  // Phase 13B: contested by the SHOOTER's defender (ds), not the handler's.
  // Phase 13C: cross-slot size mismatch (switching or thin roster) — the
  // offense posts the mismatch or shoots over it. Attributes still decide;
  // this is a small directional edge, same scale as the coaching terms.
  const sizeGap = posIdx(s.slot) - posIdx(ds.slot);
  const bigOverSmall = sizeGap >= 2, smallOverBig = sizeGap <= -2;
  let makeP, contestBy = ds;
  if (type === "three") {
    makeP = 0.115 + s.three * 0.0032 - clamp((ds.perimD - 76) * 0.0013, -0.02, 0.04) + r1(-0.015, 0.015) - rookieVar;
    if (dPhil === "perim") makeP -= 0.02;
    else if (dPhil === "prop") makeP += 0.015;
    if (scheme === "zone23") makeP += 0.01; // open over the top
    if (smallOverBig) makeP += 0.01;
    // Phase 14: exotic arc answers (same scale — share/shot quality, not teams).
    if (adj0 === "DROP_DEEP" || adj0 === "ZONE_131") makeP += 0.01;
    else if (adj0 === "TOP_LOCK") makeP -= 0.01;
    else if (adj0 === "BOX_AND_1" && defC.focusId === s.id) makeP -= 0.012;
  } else if (type === "rim") {
    const rimC = clamp(rimProt.blk * 0.0006 + rimProt.intD * 0.0004 - (ds.pf >= 5 ? 0.05 : 0), 0, 0.13);
    const base = s.dunk > 82 ? 0.325 + s.dunk * 0.0034 : 0.30 + s.layup * 0.0034;
    makeP = base - rimC + r1(-0.015, 0.015) - rookieVar;
    if (dPhil === "prop") makeP -= 0.02;
    else if (dPhil === "perim") makeP += 0.01;
    if (scheme === "zone23") makeP -= 0.015; // packed paint
    if (bigOverSmall) makeP += 0.02; // posted mismatch
    if (adj0 === "DROP_DEEP" || adj0 === "ZONE_131") makeP -= 0.012; // packed exotic paint
    else if (adj0 === "BLITZ") makeP += 0.008; // trap leaves the rim thin
    contestBy = rimProt;
  } else if (type === "post") {
    makeP = 0.065 + s.close * 0.0042 - clamp((ds.intD - 74) * 0.0012, -0.02, 0.035) - rookieVar;
    if (dPhil === "prop") makeP -= 0.015;
    if (scheme === "zone23") makeP -= 0.01; // packed paint
    if (bigOverSmall) makeP += 0.02; // posted mismatch
    if (adj0 === "ZONE_131" || adj0 === "DROP_DEEP") makeP -= 0.008;
  } else {
    makeP = 0.065 + s.mid * 0.004 - clamp((ds.perimD - 76) * 0.001, -0.02, 0.03) - rookieVar;
    if (dPhil === "perim") makeP -= 0.01;
  }
  if (clutch) makeP += s.ovr >= 90 ? 0.02 : -0.005;
  if (defC.focusId === s.id) makeP -= 0.015; // tilted D contests the focus a touch harder
  if ((offC.hypeLeft || 0) > 0) makeP += 0.02;
  makeP = clamp(makeP, 0.05, 0.8);

  const attDelta = { fga: 1, tpa: type === "three" ? 1 : 0 };
  const made = Math.random() < makeP;

  // block check on rim misses vs the protector (protect-paint sends extra help)
  if (!made && type === "rim" && Math.random() < clamp(rimProt.blk * 0.00095 * (dPhil === "prop" ? 1.3 : 1), 0.01, 0.1)) {
    emit({ q, clock, kind: "block", d: [note(S, O.abbr, s.id, attDelta), note(S, D.abbr, rimProt.id, { blk: 1 })], text: fill(pick(T.block), { s: s.name, d: rimProt.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr], creation });
    decayHype(S, O, D);
    return out;
  }

  if (made) {
    if (type !== "three" && Math.random() < (type === "rim" ? 0.1 : 0.04)) {
      ds.pf = (ds.pf || 0) + 1;
      const rb = rulesBookDefFoul(S, D.abbr, ds, q, S.phase === "ot", "and-one");
      addScore(S, out, s, O, pts, q, type, ds, match, clutch, clock, assister, creation);
      emit({ q, clock, kind: "foul", d: [note(S, D.abbr, ds.id, { pf: 1 })], text: fill(pick(T.and1), { s: s.name, d: ds.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr], foulType: "and-one", teamFoulN: rb.teamFoulN, penaltyInEffect: rb.penaltyInEffect, rule: rb.rule });
      const a1Made = shootFT(S, out, s, O, 1, q, clock);
      if (!a1Made) boardMissedFinalFT(S, out, emit, O, D, q, clock);
      scoreCheck(S, out, O, q, clock);
      decayHype(S, O, D);
      return out;
    }
    addScore(S, out, s, O, pts, q, type, ds, match, clutch, clock, assister, creation);
    scoreCheck(S, out, O, q, clock);
    decayHype(S, O, D);
    return out;
  }

  // MISS — rebound battle (coaching: crash the glass vs box out)
  const oBest = [...O.cur].sort((x, y) => y.oreb - x.oreb)[0];
  const dBest = [...D.cur].sort((x, y) => y.dreb - x.dreb)[0];
  const orebP = clamp(0.27 + (oBest.oreb - dBest.dreb) * 0.0022 + (offC.crash ? 0.07 : 0) - (dPhil === "prop" ? 0.02 : 0), 0.12, 0.45);
  emit({ q, clock, kind: "miss", d: [note(S, O.abbr, s.id, attDelta)], text: fill(pick(type === "three" ? T.threeMiss : T.miss), { s: s.name, d: ds.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr], creation });

  // Phase 13B: loose-ball fouls on the glass (Rule 12B VIII). Personal +
  // team foul both sides; offensive loose = turnover + D ball (correct under
  // strict alternation); defensive loose = bonus FTs in penalty, else the
  // foul rides a normal OREB shape (retain in-flow, same fiction as OREBs).
  if (Math.random() < 0.035) {
    const ob = wpick(O.cur, O.cur.map((p) => p.oreb));
    if (Math.random() < 0.55) {
      // defensive loose-ball foul on the glass.
      const db = matchFor(D.cur, ob.slot);
      const qi = S.phase === "ot" ? Math.max(0, S.ot - 1) : q;
      const need = Rules.penaltyApplies(S.rules.fouls, D.abbr, qi, S.phase === "ot", { clock });
      db.pf = (db.pf || 0) + 1;
      markDisqualified(S, db);
      const rec = Rules.recordTeamFoul(S.rules.fouls, D.abbr, qi, S.phase === "ot", "loose");
      if (need.penalty) {
        const teamFoulN = rec.counted ? rec.count : Rules.teamFoulCount(S.rules.fouls, D.abbr, qi, S.phase === "ot");
        emit({ q, clock, kind: "foul", d: [note(S, D.abbr, db.id, { pf: 1 })], text: fill(pick(T.looseD), { s: ob.name, d: db.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr],
          foulType: "loose-defensive", teamFoulN, penaltyInEffect: true, rule: "Rule 12B, Sec VIII(a)(4)" });
        const finalMade = shootFT(S, out, ob, O, 2, q, clock);
        if (!finalMade) boardMissedFinalFT(S, out, emit, O, D, q, clock);
        scoreCheck(S, out, O, q, clock);
        decayHype(S, O, D);
        return out;
      }
      const teamFoulN = rec.counted ? rec.count : null;
      emit({ q, clock, kind: "foul", d: [note(S, D.abbr, db.id, { pf: 1 })], text: fill(pick(T.looseD), { s: ob.name, d: db.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr],
        foulType: "loose-defensive", teamFoulN, penaltyInEffect: false, rule: "Rule 12B, Sec VIII(a)(3)" });
      emit({ q, clock, kind: "oreb", d: [note(S, O.abbr, ob.id, { oreb: 1 })], text: fill(pick(T.oreb), { s: ob.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
      const pm = Math.random() < clamp(0.3 + ob.dunk * 0.003, 0.4, 0.68);
      if (pm) {
        S.score[O.abbr] += 2;
        S.qscore[q][O === S.a ? 0 : 1] += 2;
        const psc = `${O.abbr} ${S.score[O.abbr]} — ${S.score[O === S.a ? S.b.abbr : S.a.abbr]} ${O === S.a ? S.b.abbr : S.a.abbr}`;
        emit({ q, clock, kind: "dunk", d: [note(S, O.abbr, ob.id, { fgm: 1, fga: 1, pts: 2 })], text: `${fill(pick(T.putback), { s: ob.name, v: pick(tierVerb(ob)) })} (${psc})`, a: S.score[S.a.abbr], b: S.score[S.b.abbr], star: ob.name, tabbr: O.abbr });
        scoreCheck(S, out, O, q, clock);
      }
      decayHype(S, O, D);
      return out;
    }
    // offensive loose-ball foul (over the back): pf + team foul + turnover,
    // no FTs ever, ball to the defense (Rule 12B VII(a)/VIII(a)).
    ob.pf = (ob.pf || 0) + 1;
    markDisqualified(S, ob);
    const recO = Rules.recordTeamFoul(S.rules.fouls, O.abbr, S.phase === "ot" ? Math.max(0, S.ot - 1) : q, S.phase === "ot", "loose");
    void recO;
    emit({ q, clock, kind: "foul", d: [note(S, O.abbr, ob.id, { pf: 1, tov: 1 })], text: fill(pick(T.looseO), { s: ob.name, d: dBest.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr],
      foulType: "loose-offensive", teamFoulN: null, penaltyInEffect: false, rule: "Rule 12B, Sec VII(a) + VIII(a)" });
    decayHype(S, O, D);
    return out;
  }
  if (Math.random() < orebP) {
    const ob = wpick(O.cur, O.cur.map((p) => p.oreb));
    emit({ q, clock, kind: "oreb", d: [note(S, O.abbr, ob.id, { oreb: 1 })], text: fill(pick(T.oreb), { s: ob.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
    // putback — one shot, one event
    const pm = Math.random() < clamp(0.3 + ob.dunk * 0.003, 0.4, 0.68);
    if (pm) {
      S.score[O.abbr] += 2;
      S.qscore[q][O === S.a ? 0 : 1] += 2;
      const psc = `${O.abbr} ${S.score[O.abbr]} — ${S.score[O === S.a ? S.b.abbr : S.a.abbr]} ${O === S.a ? S.b.abbr : S.a.abbr}`;
      const sig = ob.dunk > 80 && Math.random() < 0.4 ? sigLine(ob, "dunk") : null;
      const pbd = [note(S, O.abbr, ob.id, { fgm: 1, fga: 1, pts: 2 })];
      if (sig && epicOk(S, out.length)) {
        markEpic(S, out.length);
        emit({ q, clock, kind: "epic", d: pbd, text: `${sig} (${psc})`, a: S.score[S.a.abbr], b: S.score[S.b.abbr], star: ob.name, tabbr: O.abbr });
      } else {
        emit({ q, clock, kind: "dunk", d: pbd, text: `${fill(pick(T.putback), { s: ob.name, v: pick(tierVerb(ob)) })} (${psc})`, a: S.score[S.a.abbr], b: S.score[S.b.abbr], star: ob.name, tabbr: O.abbr });
      }
      scoreCheck(S, out, O, q, clock);
    }
    decayHype(S, O, D);
    return out;
  }
  emit({ q, clock, kind: "reb", d: [note(S, D.abbr, dBest.id, { dreb: 1 })], text: fill(pick(T.dreb), { d: dBest.name }), a: S.score[S.a.abbr], b: S.score[S.b.abbr] });
  decayHype(S, O, D);
  return out;
}

function decayHype(S, O, D) {
  for (const t of [O, D]) {
    const c = S.coach[t.abbr];
    if (c && c.hypeLeft > 0) c.hypeLeft--;
  }
}

// ---------- live driver: one chunk per call ----------
function liveNext(S) {
  if (!S || S.done) return null;
  const A = S.a.abbr, B = S.b.abbr;
  if (!S.started) {
    S.started = true;
    setUnits(S);
    // Phase 12.2: authentic opening tip. One draw decides the winner
    // (documented single-RNG-use addition); possession + quarter starters
    // derive from it per Rule 6 I(a)-(b). kind "info" kept for compat.
    const winner = Math.random() < 0.5 ? A : B;
    S.rules.firstPoss = winner;
    S.rules.qStarter = winner;
    S.rules.ball = "DEAD";
    S.rules.flow = "JUMP_BALL";
    S.rules.shotClock = Rules.newShotClock(S.rules.cfg);
    S.rules.shotClock.running = false;
    S.rules.shotClock.lastReason = "opening-tip";
    const cA = (S.a.cur.find((p) => p.slot === "C") || S.a.cur[4] || S.a.cur[0]);
    const cB = (S.b.cur.find((p) => p.slot === "C") || S.b.cur[4] || S.b.cur[0]);
    const e = { q: 0, clock: S.clock0, kind: "info",
      text: `Jump ball! ${A} vs ${B} — ${winner} controls the opening tip! We are underway!`,
      a: 0, b: 0,
      jb: { reason: "game-start", center: true, winner, jumpers: [cA && cA.id, cB && cB.id],
        rule: "Rule 6, Sec I(a) + Sec V(a)(1)" } };
    S.evCount++;
    return [e];
  }
  if (S.phase === "reg") {
    if (S.poss === 0 && S.q > 0 && S.needQ) {
      S.needQ = false;
      // Phase 12.2: quarter starts at the opponent's endline per Rule 6 I(b).
      // Q2/Q3: the team that did NOT gain first possession. Q4: first-poss.
      const starter = qStarterFor(S, S.q);
      S.rules.qStarter = starter;
      S.rules.ball = "DEAD";
      S.rules.flow = "PERIOD_START";
      const e = { q: S.q, clock: S.clock0, kind: "quarter", text: `--- ${QL[S.q]} begins: ${A} ${S.score[A]} — ${S.score[B]} ${B} (${starter} ball at the endline) ---`, a: S.score[A], b: S.score[B],
        periodStart: { starter, spot: "ENDLINE", rule: "Rule 6, Sec I(b)-(c)" } };
      S.evCount++;
      return [e];
    }
    if (S.clock <= 0 || S.poss >= S.possCap) {
      S.q++;
      if (S.q >= 4) {
        if (S.score[A] === S.score[B]) {
          S.phase = "ot"; S.ot = 1; S.otClock = 120; S.otPoss = 0; S.needOT = true;
          setOTUnits(S);
          return liveNext(S);
        }
        return emitFinal(S);
      }
      S.clock = S.clock0; S.poss = 0; S.needQ = true;
      setUnits(S);
      if (S.cpuAbbr) cpuCoaching(S, S.cpuAbbr);
      return liveNext(S);
    }
    const starter = S.rules.qStarter || qStarterFor(S, S.q);
    const O = S.poss % 2 === 0 ? sideTeam(S, starter) : sideTeam(S, starter === S.a.abbr ? S.b.abbr : S.a.abbr);
    const D = O === S.a ? S.b : S.a;
    // Phase 12.2: new possession -> shot clock 24, running (Rule 7 II(a));
    // showcase clock is game logic, not animation (burn below is game logic).
    S.rules.shotClock.remaining = S.rules.cfg.shotClock || 24;
    S.rules.shotClock.running = true;
    S.rules.shotClock.lastReset = S.rules.cfg.shotClock || 24;
    S.rules.shotClock.lastReason = "change-of-possession";
    S.rules.ball = "LIVE";
    S.rules.flow = "LIVE_BALL";
    const evs = possession(S, O, D, S.q, Math.max(S.clock, 1));
    // Phase 12.2: whistle / made-basket / OREB bookkeeping (Rule 5 V, 6 IV, 7 IV).
    rulesBookChunk(S, evs);
    // pace: the offense's tempo sets how much clock a possession burns.
    // slow bleeds clock (fewer trips), fast pushes (more trips, capped by possCap).
    const opace = (S.coach[O.abbr] || {}).pace || "normal";
    S.clock -= opace === "fast" ? r1(7, 13) : opace === "slow" ? r1(15, 23) : r1(11, 19);
    S.poss++;
    return evs;
  }
  // overtime
  if (S.needOT) {
    S.needOT = false;
    // Phase 12.2: every OT starts with a center jump, no basket change
    // (Rule 6 I(a), Rule 5 IV). kind "quarter" kept for compat + jb metadata.
    const w = Math.random() < 0.5 ? A : B;
    S.rules.otWinners[S.ot] = w;
    S.rules.qStarter = w;
    S.rules.ball = "DEAD";
    S.rules.flow = "OVERTIME_START";
    S.rules.shotClock = Rules.newShotClock(S.rules.cfg);
    const cA = (S.a.cur.find((p) => p.slot === "C") || S.a.cur[4] || S.a.cur[0]);
    const cB = (S.b.cur.find((p) => p.slot === "C") || S.b.cur[4] || S.b.cur[0]);
    const e = { q: 4, clock: 120, kind: "quarter", text: `--- OVERTIME: ${A} ${S.score[A]} — ${S.score[B]} ${B} (jump ball, ${w} controls) ---`, a: S.score[A], b: S.score[B],
      jb: { reason: "overtime", center: true, winner: w, jumpers: [cA && cA.id, cB && cB.id], rule: "Rule 6, Sec I(a) + Sec V(a)(2)" } };
    S.evCount++;
    return [e];
  }
  if (S.otPoss >= 8) {
    if (S.score[A] === S.score[B] && S.ot < 3) {
      S.ot++; S.otClock = 120; S.otPoss = 0; S.needOT = true;
      return liveNext(S);
    }
    return emitFinal(S);
  }
  const starterOT = S.rules.qStarter || A;
  const O = S.otPoss % 2 === 0 ? sideTeam(S, starterOT) : sideTeam(S, starterOT === S.a.abbr ? S.b.abbr : S.a.abbr);
  const D = O === S.a ? S.b : S.a;
  S.rules.shotClock.remaining = S.rules.cfg.shotClock || 24;
  S.rules.shotClock.running = true;
  S.rules.shotClock.lastReset = S.rules.cfg.shotClock || 24;
  S.rules.shotClock.lastReason = "change-of-possession";
  S.rules.ball = "LIVE";
  S.rules.flow = "LIVE_BALL";
  const evs = possession(S, O, D, 3, Math.max(S.otClock, 1));
  rulesBookChunk(S, evs); // same procedures in OT (Rule 5 IV)
  S.otClock -= r1(11, 16);
  S.otPoss++;
  return evs;
}

// ---------- CPU coaching foundation (Phase 11G; legitimate box-score info only) ----------
// Runs at quarter breaks for the designated CPU team. Reads only the same box
// score the UI shows (attempts, makes, per-player lines), never hidden RNG.
// Hysteresis: needs >=8 new opponent FGA since the last evaluation to switch.
function cpuCoaching(S, tabbr) {
  const t = tabbr === S.a.abbr ? S.a : S.b;
  const D = t === S.a ? S.b : S.a;
  const c = S.coach[t.abbr];
  if (!c) return;
  const ob = S.box[D.abbr] || {};
  let fga = 0, tpa = 0, bigFga = 0;
  const usg = [];
  for (const p of D.ps) {
    const bx = ob[p.id];
    if (!bx) continue;
    fga += bx.fga; tpa += bx.tpa;
    if (p.slot === "C" || p.slot === "PF") bigFga += bx.fga;
    if (bx.fga > 0) usg.push([p.id, bx.fga]);
  }
  if (fga - (S.cpuEvalPoss || 0) < 8 && S.cpuEvalPoss) return; // too soon to re-judge
  S.cpuEvalPoss = fga;
  const threeRate = fga > 0 ? tpa / fga : 0;
  const bigRate = fga > 0 ? bigFga / fga : 0;
  usg.sort((x, y) => y[1] - x[1]);
  const top = usg.length ? usg[0] : null;
  if (fga >= 6 && threeRate > 0.38) c.def = "perim"; // getting picked apart outside
  else if (fga >= 6 && bigRate > 0.45) c.def = "prop"; // getting pounded inside
  else c.def = "balanced";
  // one player carrying the offense? tilt the D toward him (clears otherwise)
  c.focusId = (top && top[1] >= 5 && usageTot(usg) > 0 && top[1] / usageTot(usg) > 0.30) ? top[0] : null;
  // Phase 14: HC exotic adjustment (CPU-staff only). Same box-score inputs,
  // same hysteresis gate — the drawer rotates arcade-style but never flip-flops
  // without new info. Null until real info (fga>=6), clears with it.
  if (fga >= 6) {
    try {
      c.adj = pickExoticAdj({
        evCount: S.evCount | 0,
        threeRate, bigRate,
        hasStar: !!c.focusId,
        clutch: false, trailing: false,
      });
    } catch { c.adj = c.adj || null; }
  } else c.adj = null;
  // Phase 15: the CPU HC also runs his own offense (same box-score-only
  // inputs, own hysteresis gate). Hot-shooting team bombs away, bigs eating
  // inside pounds the paint, otherwise back to the HC base identity. The hot
  // hand features (usage only, never accuracy — same discipline as focusId).
  try {
    const mb = S.box[t.abbr] || {};
    let ofga = 0, otpa = 0, obig = 0;
    const ousg = [];
    for (const p of t.ps) {
      const bx = mb[p.id];
      if (!bx) continue;
      ofga += bx.fga; otpa += bx.tpa;
      if (p.slot === "C" || p.slot === "PF") obig += bx.fga;
      if (bx.fga > 0) ousg.push([p.id, bx.fga]);
    }
    if (!(ofga - (S.cpuOffEvalPoss || 0) < 8 && S.cpuOffEvalPoss)) {
      S.cpuOffEvalPoss = ofga;
      const base = (c.hc && c.hc.offPhil) || "balanced";
      if (ofga >= 6) {
        const oThree = otpa / ofga, oBig = obig / ofga;
        c.off = oThree > 0.38 ? "bombs" : oBig > 0.45 ? "paint" : base;
        ousg.sort((x, y) => y[1] - x[1]);
        const oTop = ousg.length ? ousg[0] : null;
        c.featId = (oTop && oTop[1] >= 5 && usageTot(ousg) > 0 && oTop[1] / usageTot(ousg) > 0.30) ? oTop[0] : null;
      } else { c.off = base; c.featId = null; }
    }
  } catch { /* HC offense never blocks the sim */ }
}
function usageTot(usg) { let s = 0; for (const u of usg) s += u[1]; return s; }

// Phase 14: in-quarter arcade rotation for the CPU staff. Quarter breaks set
// the matchup answer; between them the HC cycles the drawer slowly so
// "everything is in" during live play. Deterministic (evCount-gated, box-score
// read-only, zero new RNG draws) and capped: at most every 6 events, and the
// matchup answer snaps back whenever the box demands it.
function cpuStaffTick(S, defAbbr) {
  if (!S || !S.coach || S.cpuAbbr !== defAbbr) return;
  const c = S.coach[defAbbr];
  if (!c) return;
  if ((S.evCount | 0) - (S.cpuAdjEv | 0) < 6) return; // cap the arcade spin
  const O = defAbbr === S.a.abbr ? S.b : S.a;
  const ob = S.box[O.abbr] || {};
  let fga = 0, tpa = 0, bigFga = 0;
  for (const p of O.ps) {
    const bx = ob[p.id];
    if (!bx) continue;
    fga += bx.fga; tpa += bx.tpa;
    if (p.slot === "C" || p.slot === "PF") bigFga += bx.fga;
  }
  if (fga < 6) return;
  const threeRate = tpa / fga, bigRate = bigFga / fga;
  const margin = (S.score[defAbbr] || 0) - (S.score[O.abbr] || 0);
  const clock = Math.max(S.clock | 0, S.otClock | 0);
  const clutch = clock <= 100 && Math.abs(margin) <= 8;
  try {
    c.adj = pickExoticAdj({
      evCount: S.evCount | 0,
      threeRate, bigRate,
      hasStar: !!c.focusId,
      clutch, trailing: margin < 0,
    });
    S.cpuAdjEv = S.evCount | 0;
  } catch { /* staff never blocks the sim */ }
}

function emitFinal(S) {
  if (S.score[S.a.abbr] === S.score[S.b.abbr]) S.score[S.a.abbr]++; // virtually impossible; keep a winner
  const winner = S.score[S.a.abbr] > S.score[S.b.abbr] ? S.a.abbr : S.b.abbr;
  const totals = {};
  for (const t of [S.a, S.b]) {
    const tb = { pts: 0, oreb: 0, dreb: 0, ast: 0, stl: 0, blk: 0, tov: 0, pf: 0, fgm: 0, fga: 0, tpm: 0, tpa: 0, ftm: 0, fta: 0 };
    for (const id of Object.keys(S.box[t.abbr])) for (const k of Object.keys(tb)) tb[k] += S.box[t.abbr][id][k];
    totals[t.abbr] = tb;
  }
  let potg = null, potgS = -1;
  for (const t of [S.a, S.b]) {
    for (const p of t.ps) {
      const bx = S.box[t.abbr][p.id];
      const s = bx.pts + bx.ast * 1.5 + (bx.oreb + bx.dreb) + bx.stl * 2 + bx.blk * 2 - bx.tov * 1.5 + (t.abbr === winner ? 3 : 0);
      if (s > potgS) { potgS = s; potg = { ...p, abbr: t.abbr, bx }; }
    }
  }
  S.result = { totals, winner, potg };
  const e = { q: 4, clock: 0, kind: "final", text: `FINAL: ${S.a.abbr} ${S.score[S.a.abbr]} — ${S.score[S.b.abbr]} ${S.b.abbr}. ${winner} takes it!`, a: S.score[S.a.abbr], b: S.score[S.b.abbr] };
  S.evCount++;
  S.finalEmitted = true;
  S.done = true;
  return [e];
}

// ---------- full pre-sim (classic fast path, neutral coaching) ----------
function simFull(A, B, opts) {
  const S = createLive(A, B, opts);
  const ev = [];
  let chunk;
  let guard = 0;
  while ((chunk = liveNext(S)) !== null && guard++ < 5000) ev.push(...chunk);
  return {
    events: ev, box: S.box, totals: S.result.totals, quarters: S.qscore,
    score: { ...S.score }, winner: S.result.winner, potg: S.result.potg,
    leadChanges: S.leadChanges, biggest: S.biggest,
  };
}

if (typeof window !== "undefined") window.POEngine = { simFull, createLive, liveNext, SIG, neutralCoach, cpuCoaching, cpuStaffTick, classifyViolation, VIOLATIONS, CREATIONS, coachOf: (S, abbr) => (S && S.coach ? S.coach[abbr] : null) };
