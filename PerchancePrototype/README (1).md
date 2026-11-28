# Starting 5 Time Machine — NBA Lineup Challenge

## What it is
**Draft Your Dynasty** — a menu intro leads into three modes. **▶ Play** is a sequential 1-per-team draft with a
2K-style draft room: team board (sortable roster table with positions + 2K overalls),
center stage (team arena-showcase art with the spotlighted player's name + real
uniform number overlaid on the jersey), and a spotlight panel (season, top-5 badges, PPG/RPG/APG/SPG/BPG). **🏆 Playoff mode** (`src/playoff.js`): pick a franchise, snake-draft 5 starters
from the full player pool (1,287 unique players — current season + all classic squads, best-OVR stint each) against 15 CPU teams (sortable/filterable board), then win
four best-of-3 bracket rounds with per-day sims or fully watchable games (live play-by-play:
matched-defender contests, signature dunks, tabbed live box score (team tabs with
live scores, totals row, hot-player flame), clutch finishes — plus full-screen
team-color takeover splashes on major plays, 3 timeouts, sideline coaching controls that only
affect your team, and an end-of-quarter coaching report with strengths/weaknesses and one-tap
fixes), clickable team rosters, and a champion celebration with play-again. **📅 Season mode**
(`src/season.js`): same fantasy draft against 29 CPU teams but 10-man rosters (5 starters +
5 bench) and a 29-day round-robin season — every game watchable as a full 48-minute game
(starters Q1/Q3, bench Q2/Q4, best-five OT), live standings with GB + point-diff, then a
top-2 best-of-3 championship series.
Squads come
from the 30 current NBA teams + 61 classic 2K squads — one random squad is revealed at
a time; take **exactly 1
player** from it at any open spot he is **listed** to play (e.g. Kobe Bryant is listed
`G-F`, so PG/SG/SF — never PF/C), and the next squad appears automatically. Repeat
until PG/SG/SF/PF/C are all filled — 5 teams, 5 picks. Then visit the **roster room**:
tap any drafted player for full stats plus **badges** earned from that season's numbers
(Bronze → Silver → Gold → ✨ Magical), 2K-style (Posterizer, Dimer, Anchor… plus
Paint Dominator, Rebound King, and Magical-only legends like Scoring Deity).

## Files
- `main.pjs` — `$meta` only (title/description/tags). Game is JS-driven.
- `index.html` — all UI + CSS (body contents).
- `src/app.js` — game logic (ES module, loaded from index.html).
- `src/nba-data.json` — 1.3 MB dataset: 1,314 team-seasons × full rosters with
  per-game stats, 3,819 players with career listed positions, team display info,
  and the precomputed solvable-challenge list.
- `src/pool-2k27.json` — 91 draftable squads: 30 current NBA teams + 61 classics.
- `src/overalls-2k27.json` — ~2,100 NBA 2K27 overall ratings scraped from 2kratings.com
  (Nov 2026): all 61 classic team pages (exact season+team playable rosters — every
  2K-playable player on every classic squad has his real number) + all 30 current team
  pages (active-player current ratings) + prior top-list/peak matches. Pool coverage is
  ~82% of stints; the rest show no number rather than a wrong one — 2K itself rates no
  version of those stints (players 2K lists as "Missing" from the game that season,
  e.g. '04 Prince/Rasheed; traded-away players, e.g. '01 Ratliff/Kukoč; camp cuts and
  two-ways 2K never rated).
- `src/attrs-2k27.json` — full 36-attribute 2K27 sheets for the same matched stints
  (parsed from the team pages' data attributes).
- `src/teams/` — 30 arena-showcase jersey panels (one per current franchise, ~100KB
  JPGs cropped from the user's 8 AI-generated 2×2 grids) shown in the center stage;
  name + real number overlaid as HTML. Historic pool codes map to current art
  (NJN→BRK, CHH/CHO→CHA, SEA→OKC); light jerseys (ATL/LAC/LAL) get dark ink.
- `src/court/` — 2D live-court visualizer: `court.jpg` (1280x691 top-down court
  cropped from the user's blank-court art) + `court-viz.js` (normalized 0..1
  coords, markers, HELD/PASSING/SHOOTING/FREE ball, sequential MOVE/PASS/
  SHOOT/WAIT/PARALLEL event queue, ScorePresenter + reusable showCourtEffect
  (SCORE/DREB/OREB/STEAL/BLOCK/TURNOVER/FOUL/FT), explicit possession
  metadata, REBOUND + POSSESSION_CHANGE events, smooth FREE→HELD pickup,
  Phase 7 defensive/charity events (TURNOVER/STEAL/BLOCK/FOUL/FREE_THROW,
  deterministic blockTo deflection ending FREE/ownerless, shared
  commit-on-arrival core for SHOOT + FREE_THROW — never synthesized)) + `zones.js` (central
  named-zone table + mirroring, incl. FT_LINE) + `sim-viz-adapter.js` (translates
  authoritative live-sim chunks into MOVE/PASS/SHOOT/REBOUND/
  POSSESSION_CHANGE groups plus Phase 7 steal/unforced-turnover/block/
  shooting-foul/and-one groups; bounded backlog, pacing gate, reconcile-or-drop;
  never touches engine logic) + `test-phase2.js` / `test-phase3.js` /
  `test-phase4.js` / `test-phase5.js` / `test-phase6.js` /
  `test-phase6-watch.js` / `test-phase7.js` / `test-phase8.js` / `test-phase11.js` (dev-only viz + coaching tests covering movement,
  passing, shots, rebounds, steals/blocks/turnovers/free-throws,
  live-sim wiring, quarter/skip/speed/abandon, Phase 8 polish —
  not wired into shipped UI). Rendered in the watch view; presentation-only,
  never touches the sim. Phase 8 polish: satisficing nameplate deconfliction
  (BELOW-preferred candidates, throttled, in-bounds), explicit z-layering
  court<dots<highlights<ball<tags<effects, shooter/rebounder/stealer/blocker
  emphasis, dark-outlined ball, team double-ring + contrast numbers,
  click-to-select marker with live-data panel (NAME/POS/OVR/PTS/REB/AST/FG/
  3PT/PF, missing omitted), side-by-side panel on wide screens, scorebug
  possession dot, warm scoring / cool defense / warning turnover-foul effects.
- `src/history/` — Phase 9 persistent records + universe stats (sim is authoritative:
  records only store results the sim already produced, never recalculate).
  `game-history.js` (localStorage `s5tm_history_v1`, in-memory fallback): one
  game record per completed game (watched engine games carry full box +
  quarters + totals + POTG; quick-simmed games carry score-only rows — boxes
  never invented), exactly-once by deterministic gameId, per-run universe
  identity (`PO-/SN-<time>-<rand>` minted at each draft), aggregates ALWAYS
  derived from records (GP/PTS/REB/AST/STL/BLK/TO/FG/3PT/FT + safe PPG/RPG/
  APG/SPG/BPG/FG%/3P%/FT%), season/playoff separable, id-keyed players with
  (tm, season) stint kept for display. Wiring: watch `finish()` records via
  `meta.hist` (covers live + Skip identically; abandon never reaches it),
  playoff `advanceDay`/series callbacks + season `advanceDay`/`finalsGame`
  record quick scores, `updateGame` patches seriesAfter. `test-phase9.js`
  (dev-only: TEST A–H + `printUniverse` inspector). Abandoned games leave no
  record; legacy/missing history loads safely. Phase 10 (Season Hub 2.0) reads
  this API read-only: active-run regular-season games feed streak (trailing
  W/L), last-5 recent list, per-game team/league leaders (PTS/REB/AST +
  STL/BLK/3PM team extensions, Top-3 league; regular-only, >=1 recorded box
  appearance ranks, quick-sim rows never touch leader math), game/player
  detail modals. satisficing nameplate deconfliction
  (BELOW-preferred candidates, throttled, in-bounds), explicit z-layering
  court<dots<highlights<ball<tags<effects, shooter/rebounder/stealer/blocker
  emphasis, dark-outlined ball, team double-ring + contrast numbers,
  click-to-select marker with live-data panel (NAME/POS/OVR/PTS/REB/AST/FG/
  3PT/PF, missing omitted), side-by-side panel on wide screens, scorebug
  possession dot, warm scoring / cool defense / warning turnover-foul effects.
- `src/jersey-numbers.json` — real uniform number for every one of the 1,659 pool
  stints (Basketball-Reference roster tables in `scratch/bbr-numbers/`; B-R uses a
  `<th data-stat="number">` cell — a `td`-only parser misses ~5% of rows, and
  multi-number stints like "10, 32" are stored as the first number).

## Data provenance
Scraped from Basketball-Reference (via the fetch proxy) at build time:
- 47 season per-game tables (`NBA_{1980..2026}_per_game.html`) → team stints
  (aggregate `TOT`/`2TM`/… rows excluded), stats: G, GS, MP, PTS, TRB, AST, STL, BLK, age.
- Player index A–Z → career coarse position per player id
  (`G, G-F, F-G, F, F-C, C-F, C`).
Eligibility mapping: G→PG,SG · G-F→PG,SG,SF · F-G→SG,SF,PF · F→SF,PF ·
F-C→SF,PF,C · C-F→PF,C · C→C (fallback: season single pos). Every one of the
1,314 team-seasons admits a valid 5-slot assignment (bipartite check at build time).

## Rebuilding the dataset
If rosters ever need a refresh, see `scratch/CURRENT_TASK.md` (build-time notes).
Scraper pattern: `tools.fetch_url` each season/index page to `scratch/`, parse the
`per_game_stats` tbody + `data-append-csv` ids, merge with the script in chat history,
write `src/nba-data.json`. 2026 = 2025–26 season (last completed season at build time).

## Game details
- Menu (AI-generated neutral-arena backdrop + basketball emblem, slow title reveal, ▶ Play) → squads revealed one at a time →
  take 1 player (tap player, then tap an open eligible slot; single-option picks
  auto-assign) → next squad auto-appears → 5/5 → Lock in. Picks are final;
  **Undo last pick** re-opens that squad. **Auto-pick** takes the best PPG fit.
- **Roster room** (📋 Go to roster at 5/5): roster list + side detail panel with full
  stat grid, the full **2K27 attribute sheet** (36 attributes, when 2K data exists for
  that stint), and top-5 badges. Badges live in `src/badges.js`, computed **on demand
  only for drafted players** — nothing is pre-assigned across the 3,819-player dataset.
  Badges are capped at the **best 5** per player (highest tier first).
- 27 badges across Finishing/Shooting/Playmaking/Defense/Rebounding/All-Around/Hustle/
  Rising/Legend/Magical, thresholds calibrated on the 23,031-stint dataset (Magical ≈
  top 0.1–0.3%). Badge names grounded in the real NBA 2K badge list (2K24 Finishing
  template verified online: Posterizer, Aerial Wizard, Masher, Pro Touch…).
- Draw pool = `src/pool-2k27.json`: the **30 current NBA teams** (2025–26 squads) +
  **61 classic 2K teams** (e.g. 1996 CHI, 2016 CLE, 2001 LAL) — 91 squads total instead
  of all 1,314 team-seasons. Era filter still applies (classics span 80s–10s, current
  teams are all 20s). Draw respects era + team filters (all 40 franchise codes incl.
  defunct: SEA, VAN, CHH, WSB, SDC, KCK, NJN, NOH/NOK, CHA…).
- Wrong-slot picks are rejected with the player's listing; players whose spots are
  all taken are dimmed and can't be picked.
- Lock In → grade (S/A/B/C/D) = your lineup PPG vs optimal valid draft from the same
  five squads (backtracking max-weight assignment, no player twice), plus the actual
  top-by-GS starter at each spot.
- Streak = consecutive B-or-better rounds; rounds/streak/best + filters in localStorage.

## PFA pilot (original franchises; NBA stays as provenance only)
One playable slot is swapped as a transition pilot: Las Vegas High Rollers
(`LVH`) replaces the Clippers (`LAC`) in Playoff + Season franchise lists.
NBA squads remain the draft-pool origin labels everywhere (`2026:LAC` can
still appear as a player's source squad; stints/history keep NBA codes).
- `src/pfa/league.js` — league record + seam helpers (`pfaTeam`,
  `franchiseCodes`, `pfaLogo`, `pfaBackdrop`, `pfaCourt`, `pickFloor`).
  Full rollout adds the other 24 records here and extends `slotSwap`.
- `src/pfa/logos/lvh.png` + `lvh-256.png` (sliver-cleaned), `src/pfa/arenas/lvh.jpg`.
- Seam: `teamInfo`/`teamArt`/colors consult the league first (playoff, season,
  watch); `mountCourt`/`initStaticCourt`/adapter accept a floor spec threaded
  from `meta.floor` (`pickFloor`: first PFA team wins; floor = standard court
  with that team's full logo centered — the `src/pfa/courts/*.jpg` overlay
  renders are retained on disk but NOT used).
- Proven 2026-11-17: user-LVH draft (position-valid) → live game on the Vegas
  floor in black/gold → recorded win; CPU-LVH drafted, quick-simmed, logged;
  Season grid + draft start clean; phase6-watch + phase11 (33/33) green.
- Batch 1 (Frontier 5, 2026-11-18): DSM/MWF/UTR/SSB/ALK replace the
  DEN/MIN/UTA/POR/OKC slots; logos+courts under src/pfa/ (no arena art yet —
  NBA-showcase fallback); grids + drafts verified live in both modes.
- Batch 2 (Coast 4, 2026-11-18): HWD/SDB/HNL/SAF replace LAL/SAC/GSW/PHO;
  with LVH the Coast division is complete (5/5).
- Batch 3 (South 5, 2026-11-18): AFB/MVW/NSH/NOV/TPA replace ATL/MIA/MEM/NOP/ORL
  (arenas pending division sheet).
- Batch 4 (Northeast 5, 2026-11-18): RBL/NJV/NYE/PHF/PVD replace BOS/BRK/NYK/PHI/CHO
  (PVD->CHO arbitrary; arenas pending division sheet).
- Batch 5 (Midwest 5, 2026-11-18): CHF/DHP/KYW/MNW/TGC replace CHI/DET/MIL/IND/CLE
  (KYW->IND border state, TGC->CLE in-state Ohio; arenas pending sheet).
- Batch 6 (Texas 5, 2026-11-18): DLO/ARL/MPH/OCT/SAV replace DAL/HOU/SAS/TOR/WAS
  (MPH->TOR, OCT->WAS arbitrary; arenas pending sheet). LEAGUE COMPLETE 30/30.
- Test mode (2026-11-18, user req): menu 🧪 button under Season → home/away
  pick grids → live 12-min game with FIXED legend rosters (home: Stockton,
  Kobe, Pippen, Duncan, Shaq; away: J-Will, MJ, LeBron, Draymond, Kareem),
  home floor + colors, nothing recorded (no hist ctx). src/testmode.js.
  Also fixed: PFA teamBackdrop fell through to 404 (no arenaArt anywhere) —
  now falls back to team logo (playoff/season/watch/testmode).

## Display scaling (Phase 10.5)Desktop (viewport ≥720px wide) renders into a fixed 1440×900 reference surface
(`#stage > #surface` in index.html) that `src/stage.js` uniformly scales to fit
(`scale = min(vw/1440, vh/900)`, capped at 1.25, letterboxed via flex centering;
below scale 0.5 the page falls back to unscaled scroll flow so controls stay
reachable). Every screen fits the surface through internal-scroll regions
(setup grids, draft tables, bracket, Season Hub, watch view with sticky
scorebug); modals scroll internally with sticky actions. Narrow viewports keep
the legacy responsive flow untouched. Dev helpers: `window.__stage()` returns
the live numbers, `?stagedbg=1` shows a badge; `src/stage-test.js` audits
control reachability per screen.

## Visual identity + typography (Phase 10.6)
Heritage × modern broadcast: warm near-black charcoal, aged-paper ink, hardwood
brown, restrained brass; team colors carry identity (badges/trims/takeovers),
bright color reserved for scores, CTAs and live states. Panels use spacing,
thin rules and section headers — no nested glow-cards, 7–8px radii.
- Type roles (self-hosted woff2 in `src/fonts/`, all SIL OFL 1.1 — no network
  dependency): `Arena Display` = Barlow Condensed 600/700 (screen titles, team
  names, matchup type, buttons of record); `Arena UI` = Barlow 400/500/600/700
  (body, buttons, labels, tables, modals); `Arena Stat` = IBM Plex Mono
  500/600/700 + tabular numerals (scores, clocks, ratings, standings, boxes).
  Menu wordmark keeps the user-supplied `NBA Lakers` collegiate block.
  `Supreme Spike` (personal-use only) retired and deleted.
- Buttons: brass-gradient primary (uppercase UI 700), warm-outline secondary
  (existing `.btn.ghost` markup), underline quiet (`.howlink`); fast ≤150ms
  feedback, visible `:focus-visible`, honest disabled. No large glows.
- Tables are broadcast stat sheets: display-font small-caps headers, thin row
  rules, stat-font numerals, brass selection.
- No menu entrance choreography (instantly legible; also screenshot/test-proof);
  transient game effects (takeover/epic/ceff/shake) kept, plus
  `prefers-reduced-motion` kill-switch.
- `#menuOverlay` is `align-items:flex-start` + internal scroll with
  `margin:auto` content, so short-height scroll fallback can always reach every
  menu button (was clipped when content exceeded the viewport).

## Live coaching 2.0 (Phase 11)
Head-coach gameplay for the watch view: WATCH → IDENTIFY → DECIDE → SEE
CONSEQUENCES → ADJUST. No direct player control; every strategy is a behavior
change with a tradeoff, and attributes decide success — there is no "best"
option. Neutral path is bit-identical to Phase 10 (no new unconditional RNG).
- Engine (`src/playbyplay.js`): per-team `S.coach[abbr]` =
  `{off, def, pace, featId, focusId, crash, care, hypeLeft}` (neutral defaults).
  OFFENSE Balanced/Bombs away/Pound paint bends shot weights (3s ×1.8/rim
  ×0.75/post ×0.7 vs rim ×1.7/post ×1.5/3s ×0.55) with no accuracy bonus.
  DEFENSE Balanced/Protect paint/Guard perimeter bends conceded looks
  (prop concedes arc ×1.25; perim concedes lane; perim −0.02 3P/−0.01 mid,
  prop −0.02 rim/−0.015 post; block ×1.3 vs prop; oreb conceded −0.02).
  Featured player ×1.9 usage (no make bonus); defensive focus ×0.55 target
  usage, teammates ×1.12, target −0.015 make, +0.02 team TO. Crash glass +0.07
  OREB; value ball −0.035 TO. Pace only changes clock burn (slow r1(15,23) /
  normal r1(11,19) / fast r1(7,13)). Timeout keeps its run-kill, loses the
  magical hype boost, and now opens a coaching checkpoint. CPU coaches at
  quarter breaks (reads box score: 3P rate >0.38 → perim, bigs FGA >0.45 →
  prop, top usage >0.30 + 5 FGA → focus; ≥8 new opp FGA hysteresis).
- UI (`src/watch.js` + `index.html`): one shared `renderCoachPanel` hosted in
  the live coach bar, the timeout checkpoint modal, and the quarter-break
  panel (weakness-driven one-tap fixes included). Every change posts a coach
  feed line. Options: OFF/DEF/PACE segments, FEATURE/FOCUS selects,
  CRASH/CARE/HYPE toggles. User team only.
- Tests `src/court/test-phase11.js` (dev-only): 33 checks — state lifecycle,
  offense/defense/individual behavior-vs-accuracy, pace possession counts
  (slow ~101 / normal ~130 / fast ~160 per 8-min game), CPU unit behavior,
  live UI smoke (seg → engine, feed, timeout stop/resume, quarter panel).

## Continuous court (Phase 12)
The live watch game now looks and moves like continuous basketball; the
Phase 11 sim stays 100% authoritative (no engine math changed, no outcome
ever recomputed — `src/playbyplay.js` untouched by the viz work).
- Presentation only: a new pure module `src/court/choreo.js` turns
  authoritative ids + prep'd attrs + live coach state into visual targets
  (no RNG, no rendered-position reads — deterministic). Archetypes from
  attrs+slot (RIM/STRETCH/CREATOR/SHOOTER/SLASHER + GLASS/RIMPROT/LOCK/HAWK
  tags); slot-priority + handle role plans (big inbounds, guard receives);
  off-ball develop patterns (swing/post/cut/pick, coaching-flavored, never
  the shooter); half-court establish targets shaped by OFF/DEF scheme,
  featured hub, and focus help-bends; deterministic teammate de-collision
  (directional staggers, up to 4 sweeps, every pair ≥0.05 apart).
- `src/court/court-viz.js`: PARALLEL generalizes to all event types,
  MOVE gains delayMs, new SET_POSSESSION (metadata flip, no moves),
  SPREAD (settle without flipping; POSSESSION_CHANGE = SET+SPREAD with
  identical legacy semantics), GATHER (exec-time ball-target pickup);
  per-marker `_vis {phase, role}`; possession starts null until the first
  authoritative group commits it; snap counter (`place`/`countSnap`, dev
  log); sine locomotion; velocity-capped durations.
- `src/court/sim-viz-adapter.js`: `expectDeadBall` (set only from made-FG /
  made-final-FT results, never ball reads) picks the opener — dead ball →
  full INBOUND program (retreat + inbounder/receiver + GATHER + inbound
  PASS + advance), live ball → gather/outlet + advance transition. Made
  baskets park dead at the rim; steals/TOs/blocks gather in-flow with no
  reset; OREB → SPREAD; first group opens with a metadata-only tip SET.
- Tests `src/court/test-phase12.js` (dev-only): 42 checks — queue
  primitives, zero-snap inbound sequences, full-game invariants (openers,
  continuity, score, no drops), archetypes, coaching visibility, and the
  ≥0.05 teammate-spacing matrix. Continuity is sampled over a ~300ms
  rolling window so main-thread stalls can't false-positive as teleports
  (a synthetic teleport control still trips the bar).

## Expanded playbook (Phase 12.1)
Possessions no longer repeat the same 4 develop patterns. A composable
choreography language (ENTRY → PRIMARY → RESPONSE → SECONDARY → DELIVERY →
authoritative engine event) combines ~40 reusable basketball actions into
varied multi-action possessions; the sim still decides everything.
- New pure module `src/court/playbook.js` (no DOM/sim writes/RNG —
  deterministic `h01` hashes only): 40 action builders across the P&R, post,
  perimeter, cutting, isolation, big-man, and shooter-movement families;
  explicit compatibility table (no nonsense chains); weight model blending
  archetype makeup × coaching × featured-player archetype × authoritative
  shot context (three/rim) × per-team recent-history penalty (soft, never a
  ban); genuine assist pair always staged as the FINAL pass (or the shooter
  gathers when unassisted — never an invented assist); transition shapes
  (PUSH/WING/RIM_RUN/TRAIL/EARLY_PNR/EARLY_SEAL); beat budget ≤4
  pre-delivery (+≤2 delivery) so full possessions drain inside the 14s watch
  gate at 1x (median ~7s, real-basketball pace; 4x compresses + simplifies).
- `sim-viz-adapter.js`: `actionTail` plans via the playbook and converts
  zone-name beats to marker MOVEs + real PASSes, adds same-slot defender
  reactions (track + interior help bends), records per-team primary history,
  exposes `window.__playbookDebug` (plan/families/history/transition);
  three-miss detection reads the delta's `tpa` so perimeter misses get
  perimeter choreography; post-inbound ("compact") tails run primary-only at
  1.5x move/pass pace; genuine-assist tip-off edge pitches out and back.
  Legacy 4-pattern develop kept as exception-safe fallback.
- `src/watch.js`: watch gate 10s → 14s (bound still only catches genuine
  stalls, never healthy multi-action choreography).
- Tests `src/court/test-phase12_1.js` (dev-only): 25 checks — balanced
  breadth (≥12 primaries vs 4 baseline, ≥40 two-sequences, ≥25% multi,
  max run ≤3), coaching bends, 5-lineup archetype matrix, featured-player
  bends, defensive counters, event compatibility, genuine-assist delivery,
  determinism, coverage (≥18 primaries/600), no-dominance, 4x compression.
  `src/playbyplay.js` untouched (verified: zero 12.1 markers).

## Game flow & rules foundation (Phase 12.2)
The live game now proceeds like organized basketball — a distinct RULES layer
(`src/rules/`: `config`, `clocks`, `spots`, `fouls`, `flow`, `index` facade)
sits between the authoritative sim and the presentation, and the engine keeps
additive `S.rules` bookkeeping (tip winners, quarter starters, team fouls +
penalty flags, 24/14 shot clock, LIVE/DEAD ball) without changing any outcome
(zero new RNG draws — sim stream is bit-identical). Rulebook: 2026-27 Official
NBA Playing Rules; `src/rules/RULEBOOK_COVERAGE.md` is the coverage manifest
(audit + per-section status + deviations + the 48-item completion report).
- Center jump opens the game + every OT (JUMP_BALL staging); Q2/Q3 start with
  the other team, Q4 with the first-possession team (Rule 6 I).
- Made baskets / made final FTs park dead → rules-driven endline inbound with
  baseline privileges; missed final FTs rebound live (Rule 9 I/III).
- Shooting fouls (2/3 FTs) + and-ones (FG commits, then 1 FT) carry team-foul
  counts and penalty flags (4/3 quotas + last-2-min grace); 6th foul flags DQ
  (sub system deferred, documented). WHISTLE cadence + Rule 9 lane formation.
- Timeouts: 7/2 allowances, 4th + late-4th caps, dead-or-control validity,
  clock freeze, excessive→technical, last-2-min advance eligibility surfaced.
- Central 14-query API (`shouldGameClockRun`, `shotClockResetFor`,
  `describeThrowIn`, `whoReceivesPossession`, `howManyFreeThrows`,
  `whatRestartIsRequired`, timeout/period queries…) — the only clock/
  possession/restart API the game needs. `window.__rules()` inspects it live.
- Tests `src/rules/test-phase12_2.js` (dev-only): 98 checks — unit matrix +
  required flow tests (tip, made basket, OOB, shooting foul, and-one,
  final-FT miss/make, shot clock, period end, OT incl. multiple, adapter
  handoff) + sim-balance + compat guards. Never invents a whistle: live
  whistles trace to sim events; the rest is synthetic-tested procedure.

## Officiating crew + live violations (Phase 12.3)
Rule 2 is now visible on the floor: a 3-ref crew (R1 crew chief, R2, U —
striped-shirt dots, triangle parking) presents every stoppage. R1 walks to
the circle and tosses opening/OT jumps; the nearest ref runs in on every
whistle and makes the call — small FOUL at the fouler plus a big red FOUL!
over the calling ref, white VIOLATION signal text (TRAVELING, 8-SECOND,
BACKCOURT, OFFENSIVE 3 SECONDS, SHOT-CLOCK, CARRYING) over the calling ref.
- The engine deterministically classifies ~1/3 of unforced turnovers into
  the six violation families (evCount-gated rotation, zero new RNG draws —
  same turnover, same outcome; backcourt-only calls need backcourt
  stoppage context). Violation chunks go dead-ball → ref signal → next
  group inbounds at the rules spot (midcourt for 8-sec/backcourt,
  FT-extended sideline otherwise); generic giveaways keep the live route.
- Feed shows the ref's signal (`🚨 TRAVELING — …`); `window.__rules()`
  unchanged. Still deferred: goaltend, disconcertion, held-ball jumps,
  defensive-3s retain, subs/ejections, replay/challenge.
- Tests `src/court/test-phase12_3.js` (dev-only): 50 checks — table + spots,
  determinism/no-RNG/gating, crew presence/parking/nearest, violation
  dead-ball + spot inbound, FOUL! on fouls, R1 toss + TIP, full-game
  convergence. Full matrix green (12.3 50/50 · 7 48/48 · 11 33/33 · 12
  42/42 · 12.1 25/25 · 12.2 98/98 · watch 20/20 · mobile 7/7 · 9 38/38 ·
  8 36/36 · 6 34/34 · 2/3/4/5 COMPLETE).

## Team menus + six new sets + coverages (Phase 13A)
First slice of the NBA-playbook plan: presentation-only, zero sim changes.
- New pure module `src/court/team-menus.js` (no DOM/sim/RNG): six style
  archetypes (PNR / HORNS / MOTION / POST / SHOOTERS / BALANCED), each with
  3 primaries + 2 counters; `menuForTeam` hashes the abbr deterministically
  (5 styles across 12 sampled teams) and `coverageForTeam` deals drop/switch/
  hedge/ice. Weights are soft (menu 1.9/1.4/0.75 — bends, never bans).
- `src/court/playbook.js`: six new primaries — HORNS (elbows entry, side
  PNR), SPAIN (PNR + back-screen on the roller), FLOPPY (baseline double
  screen for a shooter), HAMMER (baseline drive + weak-corner drift), DELAY
  (5-out top handoff), WEDGE (twin-low wedge, shooter over the top) — each
  with COMPAT rows, base weights ~4-5, and archetype/coach/event bends; plus
  coverage counters (switch→slip/pop, drop→pop/trail, hedge→slip/roll,
  ice→drive) and switch/drop response branches. planPossession takes
  teamAbbr/defAbbr (menu/coverage resolve inside) and tags
  plan.menu/plan.coverage.
- `src/court/sim-viz-adapter.js`: passes offAbbr/defAbbr through; defender
  reactions add coverage geometry (drop sinks, hedge shows high, ice forces
  sideline, switch plays tight — all visual, no outcomes).
- Tests `src/court/test-phase13a.js` (dev-only): 14 checks — new families
  registered/eligible/bounded/deterministic, menus stable + differentiating,
  coverage bends + tagging, rim/three compatibility, genuine-assist delivery
  preserved. Full matrix green (13a 14/14 · 12.1 25/25 · 12 42/42 · 11 33/33
  · 12.3 50/50 · 12.2 98/98 · watch 20/20 · 7 48/48 · 9 38/38 · 8 36/36 ·
  6 34/34 · mobile 7/7 (fresh phone load) · 4 44/44 · 5 48/48 · 2/3
  COMPLETE). Live CHF-vs-HWD verified on canvas
  (scratch/shots/phase13a-live2.png): refs in triangle, set spacing clean.

## Sim shot creation + charges + loose-ball fouls (Phase 13B)
Second slice of the NBA-playbook plan: the sim now authors HOW each look is
generated, and the bookkeeping covers Rule 12B VII/VIII.
- `src/playbyplay.js`: `pickCreation` (pnr/post/screen/drive/iso) from
  personnel reads (handler handle+pass, roller rim, shooter gravity), bent
  softly by featured/focus, philosophy, team menu, and coverage. `resolveLook`
  authors shooter + shot-type mix + assister per creation (roller finishes,
  post entries to bigs, screens to shooters, drive kicks/rolls) and rides
  every shot event as `creation`, so the viz stages the matching family
  instead of guessing. Philosophy bends the creation-conditioned TYPE mix
  only (bombs/paint move three share, never accuracy); the featured handler
  finishes more of his own creations; the focus target is excluded from
  fed-shooter lists (reads the DEFENSE's focus).
- Charges: rim-driving handlers can lower the shoulder (creation drive/pnr) —
  offensive foul, personal + turnover, NO team foul, NO free throws, ball to
  the defense (Rule 12B VII(a)). Loose-ball fouls in the rebound battle:
  defensive loose (penalty → 2 FTs; no penalty → foul + OREB + putback shape,
  ball stays live) and offensive loose (personal + turnover, no FTs, D ball).
- Assists are authored per creation (screen/kick finishes usually fed; isos
  rarely) and ride make events explicitly; `CREATIONS` exported for tests.
- `src/court/playbook.js`: CREATION_FAMS map + `weightFor` 1.6x/0.85x lift +
  `plan.creation` tag; `sim-viz-adapter.js`: creation threaded through both
  actionTail calls, `groupOffensiveFoul` + `groupLooseFoul` routing (penalty
  tail mirrors FTs; retain mirrors OREB/putback/SPREAD); `watch.js` feed
  labels OFFENSIVE FOUL / LOOSE-BALL FOUL.
- Tests `src/court/test-phase13b.js` (dev-only): 14 checks — all five
  creations authored over real games, assist-rate ordering (screen/drive >
  iso), post→bigs, charge shape (pf+tov, no FTs/team foul, ledger excludes
  charges), loose shapes both arms, determinism, FG% band, planner creation
  bends. Sim balance intact (FG% 41–48% across suite checks; philosophy moves
  shares, never makes).
- Verification repairs: resolveLook initially routed most shots around the
  coached type mix, diluting the Phase-11 philosophy effects — restored
  inside the new architecture (no new RNG draws; neutral streams
  bit-identical). Test-side stream-reshuffle calibrations only: 13b C3 ledger
  over 10 games; 12.3 U3 breadth over 4 seeds + F2 clean-pair search; 12 T1 +
  12.2 F2b rolling-make wait; 12.2 F4b live-board expectation (Rule 9), F10
  FT-game scan, R1 pooled LCG-spaced seeds, 4x presentation speed (assertions
  speed-independent). Full matrix green (13b 14/14 · 13a 14/14 · 12.1 25/25 ·
  12 42/42 · 11 33/33 · 12.3 50/50 · 12.2 98/98 · watch 20/20 · 7 48/48 · 9
  38/38 · 8 36/36 · 6 33/33 — one conditional putback branch not taken in the
  fixture · mobile 7/7 (fresh 390px load) · 4 44/44 · 5 48/48 · 2/3 COMPLETE).
  Live ATL-vs-BOS verified on canvas (scratch/shots/phase13b-live.png): refs
  in triangle, sets + spacing clean.

## Defense as a real scheme (Phase 13C)
Third slice of the NBA-playbook plan: every team gets a base defensive
identity (man | 2-3 zone | switching man) that bends what the offense gets,
how it gets it, and how it converts — with the viz shell to match.
- `src/court/team-menus.js`: `schemeForTeam` (hash-stable, salted so scheme
  doesn't correlate with coverage/style) + `debugMenu` reports it.
- `src/playbyplay.js`: `pickCreation` bends the path (zone: perimeter up,
  paint dives down; switch: iso/post mismatch-hunt up, PNR down);
  `resolveLook` bends the type mix (zone kick-out threes up, roller dives
  throttled); make-rate tradeoffs (zone: rim/post down, arc up; switching
  cross-slot — picked on an evCount rotation, zero new RNG draws — lets bigs
  post smalls and smalls shoot over the top); turnover lane pressure (zone
  passing lanes up). Iso mix respects the packed paint too. Man stays
  bit-identical (no bends, no new draws — all prior streams preserved).
- `src/court/playbook.js`: `weightFor` scheme bends (zone → perimeter
  families, switch → MISMATCH/iso, off the screen game) + new response
  branches (zone concedes → kick-out response; switch vs PNR → MISMATCH);
  `planPossession`/`explainWeights` thread `scheme` through.
- `src/court/choreo.js` + `sim-viz-adapter.js`: the establish shell reads the
  scheme tag — zone guards AREAS (two up top, three across the paint, ZONE
  roles), switching plays chest-to-chest (SWITCH roles) — at both half-court
  sites and the plan tail (adapter's `coachWithScheme`).
- Tests `src/court/test-phase13c.js` (dev-only): 17 checks — stable/dealt
  identity, coverage-matched creation bends both ways, zone arc/rim tradeoff
  on makes, cross-slot foul mechanism + mismatch quality, determinism,
  balance band, planner bends, zone/switch/man shells. Full matrix green
  (13c 17/17 · 13a 14/14 · 13b 14/14 · 12.1 25/25 · 12 42/42 · 11 33/33 ·
  12.3 50/50 · 12.2 98/98 · watch 20/20 · 7 48/48 · 9 38/38 · 8 36/36 ·
  6 34/34 · mobile 7/7 (fresh 390px load) · 4 44/44 · 5 48/48 · 2/3
  COMPLETE). Live ATL-vs-DHP (zone) verified on canvas
  (scratch/shots/phase13c-live.png): refs in triangle, FT procedure clean.

## Over-and-back paint guard (Phase 13D fix A)

Fix for the reported visual where the ball visibly goes back over the
half-court line and back into the play on live-ball (non-inbound) switches.
Presentation-only — the sim stays authoritative, zero new RNG draws.
- `src/court/court-viz.js`: establishment is a recomputed physical fact
  (`carryEstablished`: ball HELD by a visible owner of the possession team,
  settled 0.03 inside the frontcourt — no stored flag to go stale). While
  established, a ball-carrier MOVE whose target lies across midcourt clamps
  frontcourt-side (`clampCarryTarget`, wired into the MOVE branch), and a
  PASS to a teammate still standing across the line holds its release
  (bounded, gen-checked position poll, always throws on timeout) until the
  receiver reaches the frontcourt side (`passReleaseHold`, wired into the
  PASS branch). Non-owners are never constrained (defense/gatherers run
  free); forward advances are untouched (the rule only fires when the owner
  STARTS in the frontcourt); queue timing is unchanged (clamp, no extra
  beats). Deliberate deviation from the report's waypoint/two-leg sketch:
  a clamp and a release-hold give the same guarantee with zero timing change.
- Verified: 12/12 isolated functional checks (establish/clamp/passthrough/
  exempt/advance/mirror), plus full suites green with the guard live —
  phase 12 velocity/continuity asserts hold (no teleports, sane maxVel).
  Sim deliberately still can't whistle it (no ball-position state — that
  would be fix B, the engine rule, not taken here).

## Run-it-up transitions (Phase 13D-b)

Follow-up to the over-and-back guard, same user direction: on a live-ball
(non-inbound) possession change the new side just runs the ball — no
up-then-back-then-over sequencing to complete the play.
- `src/court/sim-viz-adapter.js` `heldTransition`: the outlet pitch-back
  is gone — whoever secures it (rebounder, stealer) pushes it himself while
  everyone runs to the new spots. Deterministic, no RNG, sim untouched.
- `src/court/court-viz.js` GATHER: smart-skip — when the ball is already
  HELD by a visible teammate of the possession team (handler pre-event,
  rebounder retained), the designated gatherer no longer runs over to take
  it off him and hand it back; the holder keeps it and runs. Loose balls
  (turnover drift, block deflect, tip) gather exactly as before.
- Verified: 6/6 isolated GATHER checks (skip/move-identity, free-ball
  gather, foe-held gather) + suites green with both changes live.

## Sideline staff + exotic drawer (Phase 14)

The bench comes alive: every team gets a Head Coach (gameplan identity:
style/menu + coverage + scheme + the in-game exotic call) and an Assistant
Coach (rotation-chain detail tag: STUNT | TAG | XOUT | SHRINK). Six loud
arcade looks (BLITZ, DROP_DEEP, TOP_LOCK, SWITCH_ALL, ZONE_131, BOX_AND_1)
live in the drawer; the CPU staff rotates through them situationally —
quarter breaks set the matchup answer from the box score, and between them
the HC cycles the drawer slowly (evCount-gated, box-score read-only, zero
new RNG draws, capped at most every 6 events, matchup answer snaps back
whenever the box demands it). Man streams stay bit-identical.
- `src/court/team-menus.js`: `EXOTIC_ADJS`, `acForTeam` (hash-stable),
  `staffForTeam` (full HC+AC identity), `pickExoticAdj` (pure picker),
  `debugMenu` reports coverage/scheme/ac/exotics.
- `src/playbyplay.js`: `neutralCoach` gains `hc` + `adj` (both start null);
  `cpuStaffTick` runs the in-quarter arcade rotation.
- `src/watch.js`: C/AC staff chips flank the clock in the sticky scorebug
  (team colors, letters only; titles name the live HC call + AC tag).
- Tests: phase-11 Test F covers the CPU foundation (perimeter answer,
  star focus, hysteresis, neutral-without-info, never-crashes).

## Offense through the Head Coach (Phase 15)

The HC now owns the offensive gameplan too: philosophy (bombs / paint /
balanced) + tempo (fast / normal / slow) derive from the style identity
(POST grinds the paint slowly, SHOOTERS bombs away, MOTION pushes, the rest
run balanced/normal), and every team opens on its HC's gameplan — `createLive`
seeds `S.coach[abbr]` with the full staff identity (`{hc, off, pace}`) before
dev presets merge on top, so the CPU/user adjust from a base, never from a
blank slate. `neutralCoach` itself is unchanged (still neutral balanced).
- `src/court/team-menus.js`: `offPhilForTeam`, `paceForTeam`, `offPhilOf`
  (resolves a phil string, a live `{off}` state, an `{offPhil}` fragment, or
  a full `{hc:{offPhil}}` state — unknown shapes fall back to balanced).
- `src/playbyplay.js`: HC-seeded opening gameplan + CPU HC offense manager
  inside `cpuCoaching` (same discipline as defense: box-score-only inputs,
  own 8-FGA hysteresis gate — hot-shooting team bombs, bigs eating inside
  pounds the paint, otherwise back to the HC base; the hot hand features by
  usage only, never accuracy).
- `src/court/playbook.js` (`planPossession` takes `ctx.staff`, plans carry
  `plan.hc`), `src/court/choreo.js` (spots/targets normalize through
  `offPhilOf`), `src/court/sim-viz-adapter.js` (threads the offense staff),
  `src/watch.js` (coach bar opens on the HC gameplan and names it in the
  header, e.g. `ATL · POST · paint`).
- Discipline throughout: zero new RNG draws; multiplier/threshold/weight
  changes only; presentation-vs-sim separation preserved.
- Stream-shift recalibrations (documented at each edit site, no engine
  outcomes touched): phase-11 Test A asserts the HC-seeded reset, Tests
  B–E pin explicit balanced/normal baselines (ATL's paint/slow identity
  otherwise sits under the levers); Test D additionally pins pace (pace
  changes possession counts, which shifts the stream); phase-8 def scan
  skips and-1 chunks (a made FG + foul + FT is offense, not a defensive
  sequence); 12.2 F7b scans seeds [99, 7, 13, 21] (seed 99's stream holds
  no clean OREB — its lone OREB is an immediate putback, correctly not
  14); 12.2 R1 runs 8-minute games (a 2-min pool is ~80 FGA, SE ~5% —
  the same trio pools 44.6% on ~300 FGA, same precedent as 13c C7).
- Full matrix green (11 33/33 · 12.3 50/50 · 7 48/48 · 8 36/36 · 6 34/34 ·
  watch 20/20 · 12 42/42 · 12.1 25/25 · 13a 14/14 · 13b 14/14 · 13c 17/17 ·
  12.2 98/98 (R1 44.6%) · 9 38/38 · 4 44/44 · 5 48/48 · 2/3 COMPLETE ·
  mobile 7/7 fresh 390px load). Live shot:
  scratch/shots/phase15-coachbar.png (ATL · POST · paint, Pound paint +
  Slow active, C/AC chips in the bug, no 390px overflow).
