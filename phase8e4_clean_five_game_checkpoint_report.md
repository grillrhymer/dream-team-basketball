# Phase 8E.4 clean five-game checkpoint

**Diagnostic only — not a balance sample.** No tuning was performed. No sixth game or 50-game suite was run.

## A. Batch integrity

- Exactly seeds 8126001–8126005, CHF/KYW, authentic 12-minute periods, alternating home court, Real-Time execution.
- Five completed games, 957,715 fixed ticks, 687.0 seconds elapsed. The JSON's 683.9 seconds is measured before final report serialization; the run log includes that overhead.
- The dedicated runner reused the existing deterministic development-roster factory and coaching setup. Before Game 1, all player IDs matched the previous checkpoint; the current stint keys and slots are recorded in the JSON. The earlier checkpoint did not record stint keys, so their historical identity cannot be independently established from that artifact.
- Before Game 1: the extra-pass catch used the receiver's actual position; the existing self-generated 8D artifact had matching start/end identifiers; `main.tscn` was the normal main scene; output paths were unused.
- All 423 [pre-run source, data, runner and historical-artifact SHA-256 fingerprints](../../.copilot/session-state/c94f8259-04aa-46c5-9153-f0fab0d42f35/files/phase8e4_clean_pre_hashes.json) matched after Game 5. No added files were found in the hashed engine/data directories.
- No gameplay invariant, authoritative reconciliation or lifecycle failures were detected. **However, the possession tracker misattributed a small number of continuation events**, described in W below. Thus telemetry reconciliation was not perfect, despite the runner's PASS.

Raw data: [checkpoint JSON](phase8e4_clean_five_game_checkpoint.json). Run record: [checkpoint log](phase8e4_clean_five_game_checkpoint_run.log). Runner: [checkpoint script](debug/phase8e4_clean_checkpoint.gd).

## B. Game results

Scores are CHF–KYW.

| Seed | Home | Score | Winner | OT | Ticks | Game runtime, s | RNG draws |
|---|---|---:|---|---:|---:|---:|---:|
| 8126001 | CHF | 267–300 | KYW | 0 | 194,345 | 136.76 | 3,003 |
| 8126002 | KYW | 236–301 | KYW | 0 | 192,107 | 134.63 | 3,056 |
| 8126003 | CHF | 277–238 | CHF | 0 | 190,227 | 134.06 | 3,042 |
| 8126004 | KYW | 248–265 | KYW | 0 | 191,920 | 134.16 | 3,186 |
| 8126005 | CHF | 232–252 | KYW | 0 | 189,116 | 133.32 | 3,072 |

### Per-game team statistics

Percentages with zero attempts are shown as 0.0 rather than interpreted as shooting performance.

| Seed | Team | Pts | Poss | ORtg | FG | FG% | 2P | 2P% | 3P | 3P% | FT | FT% | ORB | DRB | Reb | Ast | TO | Stl | Blk | PF |
|---|---|---:|---:|---:|---|---:|---|---:|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 001 | CHF | 267 | 199 | 134.2 | 113/200 | 56.5 | 109/193 | 56.5 | 4/7 | 57.1 | 37/46 | 80.4 | 33 | 46 | 79 | 67 | 13 | 9 | 10 | 43 |
| 001 | KYW | 300 | 200 | 150.0 | 124/211 | 58.8 | 121/208 | 58.2 | 3/3 | 100.0 | 49/61 | 80.3 | 46 | 59 | 105 | 76 | 10 | 11 | 10 | 34 |
| 002 | CHF | 236 | 190 | 124.2 | 106/211 | 50.2 | 105/206 | 51.0 | 1/5 | 20.0 | 23/31 | 74.2 | 50 | 38 | 88 | 68 | 15 | 16 | 11 | 41 |
| 002 | KYW | 301 | 190 | 158.4 | 125/210 | 59.5 | 122/206 | 59.2 | 3/4 | 75.0 | 48/55 | 87.3 | 54 | 59 | 113 | 72 | 16 | 15 | 15 | 25 |
| 003 | CHF | 277 | 192 | 144.3 | 122/199 | 61.3 | 116/191 | 60.7 | 6/8 | 75.0 | 27/36 | 75.0 | 39 | 55 | 94 | 82 | 17 | 16 | 13 | 34 |
| 003 | KYW | 238 | 190 | 125.3 | 102/209 | 48.8 | 100/205 | 48.8 | 2/4 | 50.0 | 32/38 | 84.2 | 52 | 44 | 96 | 65 | 17 | 14 | 12 | 30 |
| 004 | CHF | 248 | 193 | 128.5 | 113/214 | 52.8 | 111/209 | 53.1 | 2/5 | 40.0 | 20/23 | 87.0 | 48 | 55 | 103 | 79 | 19 | 12 | 20 | 47 |
| 004 | KYW | 265 | 193 | 137.3 | 104/210 | 49.5 | 101/206 | 49.0 | 3/4 | 75.0 | 54/66 | 81.8 | 57 | 55 | 112 | 64 | 13 | 19 | 14 | 26 |
| 005 | CHF | 232 | 187 | 124.1 | 105/230 | 45.7 | 99/222 | 44.6 | 6/8 | 75.0 | 16/19 | 84.2 | 65 | 57 | 122 | 69 | 16 | 6 | 12 | 29 |
| 005 | KYW | 252 | 186 | 135.5 | 111/202 | 55.0 | 107/193 | 55.4 | 4/9 | 44.4 | 26/33 | 78.8 | 37 | 61 | 98 | 74 | 8 | 14 | 16 | 21 |

## C. Team means

Counts are per game; shooting percentages and ORtg are pooled across the five games.

| Metric | CHF | KYW |
|---|---:|---:|
| Points | 252.0 | 271.2 |
| Possessions | 192.2 | 191.8 |
| Points / 100 possessions | 131.1 | 141.4 |
| FGM / FGA; FG% | 111.8 / 210.8; 53.0% | 113.2 / 208.4; 54.3% |
| 2PM / 2PA; 2P% | 108.0 / 204.2; 52.9% | 110.2 / 203.6; 54.1% |
| 3PM / 3PA; 3P% | 3.8 / 6.6; 57.6% | 3.0 / 4.8; 62.5% |
| FTM / FTA; FT% | 24.6 / 31.0; 79.4% | 41.8 / 50.6; 82.6% |
| Offensive / defensive / total rebounds | 47.0 / 50.2 / 97.2 | 49.2 / 55.6 / 104.8 |
| Assists / turnovers / steals / blocks | 73.0 / 16.0 / 11.8 / 13.2 | 70.2 / 12.8 / 14.6 / 13.4 |
| Personal fouls | 38.8 | 27.2 |

## D. Possession development

A possession starts on a control change or a period split; an offensive rebound retains it. Durations use fixed simulation ticks, including stoppage/setup time represented by that tracker. Transition means a live-ball control change; inbounds and the opening possession are settled.

| Metric | CHF | KYW |
|---|---:|---:|
| Mean / median possession, s | 8.22 / 7.78 | 8.32 / 7.87 |
| Settled mean / median, s | 8.43 / 7.88 | 8.56 / 8.12 |
| Transition mean / median, s | 7.80 / 7.43 | 7.90 / 7.27 |
| Mean time to halfcourt, s | 2.57 | 2.56 |
| Mean possession start to first action, s | 4.51 | 4.57 |
| Mean halfcourt to first action, s | 1.94 | 2.02 |
| Tracked actions / possession | 1.330 | 1.384 |
| `ACTION_SELECTED` events / possession | 1.288 | 1.298 |

Halfcourt-to-action means use the 954 CHF and 952 KYW possessions with both ordered observations; missing observations are excluded. Pooled means and medians are used above.

Across 1,920 tracked possessions: 10 had no action, 1,426 had one, 357 had two, and 127 had three or more. The tracker defines the first-terminal bucket as **zero or one action**: 1,436/1,920 = **74.8%**, versus 18.6% two-action and 6.6% three-plus. This run counts extra-pass and reversal continuations in addition to `ACTION_SELECTED`; earlier 8E.3 counted only selections, so these depths are not directly identical. Boundary attribution also limits precision.

An event-linked check of the **1,725 possessions with an identifiable first shot** found 1,614 (93.6%) had only one tracked action by that first shot; 94 had two and 17 had three-plus. Some apparent full-possession depth therefore comes after offensive rebounds, not necessarily before the first shot.

## E. Continuation

Raw world events show **0 RESET**, **0 BALL_REVERSAL**, **133 EXTRA_PASS catches** and **478 ORB_RESET** events. Team extra-pass catches: CHF 45, KYW 88. Per-possession tracker totals for extra passes are CHF 46 and KYW 87; use the raw team counts, not those attributed totals.

## F. Primary action distribution

Of 1,910 possessions with an observed primary action:

| Primary family | Count | Share |
|---|---:|---:|
| Post | 416 | 21.8% |
| Drive | 351 | 18.4% |
| Pick-and-roll | 333 | 17.4% |
| Isolation | 275 | 14.4% |
| Drive-and-kick | 275 | 14.4% |
| Off-ball screen | 260 | 13.6% |

Ten possessions had no recorded primary action. All action selections, including secondary actions, totaled 2,483: drive-and-kick 764, post 438, drive 365, pick-and-roll 354, isolation 285, off-ball screen 277.

## G. Primary versus final creation

Shot proposals retain both fields. Examples: primary post → `DRIVE_KICK` 106, primary P&R → `DRIVE_KICK` 86, primary drive → `DRIVE_KICK` 84, primary isolation → `DRIVE_KICK` 73, primary off-ball screen → `DRIVE_KICK` 57. These are associations, not proof that each transition happened before the first shot.

Immediate sources, with **proposals / official FGA / 3PA**:

| Source | Proposals | FGA | 3PA |
|---|---:|---:|---:|
| DRIVE_KICK | 730 | 703 | 44 |
| DRIVE_FINISH | 303 | 287 | 13 |
| PICK_AND_ROLL_HANDLER | 317 | 306 | 0 |
| OFF_BALL_SCREEN | 273 | 258 | 0 |
| POST | 269 | 259 | 0 |
| ISOLATION | 216 | 204 | 0 |
| POST_KICK_OUT | 78 | 76 | 0 |
| PUTBACK | 3 | 3 | 0 |
| P&R roller / popper | 0 | 0 | 0 |

The 2,189 proposals include 93 missed shooting-foul proposals that are not official FGA. No separate transition creation-source label was recorded; transition classification is possession-based.

## H–I. Shot geography and organic perimeter attempts

All shots below are **official FGA**, not controlled-validator attempts.

| Zone | FGM | FGA | Share of 2,096 FGA |
|---|---:|---:|---:|
| Rim | 1,082 | 2,024 | 96.6% |
| Midrange | 9 | 15 | 0.7% |
| Top three | 34 | 57 | 2.7% |
| Left wing three | 0 | 0 | 0% |
| Right wing three | 0 | 0 | 0% |
| Left corner three | 0 | 0 | 0% |
| Right corner three | 0 | 0 | 0% |
| Other recorded zones | 0 | 0 | 0% |

**ORGANIC CORNER THREE OBSERVED: NO.** **ORGANIC WING THREE OBSERVED: NO.**

There were 57 three-point attempts, 5.7/team/game, 2.7% of FGA, and 34 makes. The 59.6% pooled conversion is a small-sample observation, not a basis for tuning.

## J. Contest context

Internal resolver categories, not official tracking categories:

| Category | FGA | FGM | FG% | 3PA |
|---|---:|---:|---:|---:|
| Open | 160 | 104 | 65.0% | 56 |
| Light contest | 204 | 133 | 65.2% | 1 |
| Contested | 512 | 274 | 53.5% | 0 |
| Heavy contest | 1,220 | 614 | 50.3% | 0 |

## K–N. Creation paths

- **Drive-and-kick:** 275 primary possessions and 764 total selections; 757 completed passes labeled `DRIVE_AND_KICK`. Immediate `DRIVE_KICK` produced 703 FGA: 655 rim, four midrange and 44 top threes. There were no recorded wing or corner attempts from it. The pass total includes continuation actions, not just the first kick.
- **Extra pass:** 133 completed catches, 26.6/game: CHF 45, KYW 88. On the catch tick, recorded decisions were 70 drive, 51 kick-out, 10 shoot and two not attributable. Event-linked analysis found 78 distinct later FGA by the same receiver in the same possession, including eight threes; this is association, not proof every shot was directly caused by that pass. Catch positions/zones were not recorded. All eight associated threes were top-zone shots. The separate pre-run focused fixture verified physical movement and actual-position catching; the game telemetry does not independently record every player's catch position.
- **P&R popper:** No `PNR_ROLL_PASS` catches, popper/roller shot proposals or perimeter attempts were recorded. Popper drives/passes cannot be separately measured here.
- **Post kick-out:** 416 primary post actions and 432 completed post-entry passes. `POST_KICK_OUT` produced 78 proposals and 76 FGA, all rim, with zero 3PA. A further extra pass specifically caused by post kick-out is not identifiable from these fields.
- **Off-ball screen:** 260 primary actions; 258 source-attributed FGA, all rim, with no midrange or threes. Curl-specific endpoints are not recorded.

## O–P. Offensive rebounds and FGA

There were 481 offensive rebounds and 529 defensive rebounds, out of 1,010 resolved reboundable misses: 970 from field goals and 40 from free throws. Pooled ORB rate, ORB / (ORB + opponent DRB), was 47.6%.

Raw events show 478 ORB resets and 474 completed `ORB_RESET_PASS` catches; three immediate putbacks produced three FGA. That is 0.62 putback attempts and 99.38 reset events per 100 offensive rebounds. Using event-linked possessions, **441 distinct official FGA followed a reset in the same possession**, all labeled `DRIVE_KICK`; this association does not establish that the reset directly caused each shot. No post-reset P&R shot was observed, so the intended P&R source behavior after an ORB reset remains untested. Immediate putbacks retained `PUTBACK`; no leakage of that label was observed in those linked later shots.

FGA / possession: CHF **1.097**, KYW **1.087**. Offensive rebounds retain possession and allow additional FGA, so the high ORB volume is associated with elevated FGA per possession; this sample does not quantify causation.

## Q–S. Fouls, assists and turnovers

- 330 personal-foul commits: 201 shooting and 129 non-shooting; 408 free-throw commits. FTA/FGA: CHF 0.147, KYW 0.243; FTA/possession: CHF 0.161, KYW 0.264.
- 2,531 drive-foul evaluations and 2,079 eligible shot-foul evaluations. The shot counter represents proposals with positive foul probability; contact-qualified drive opportunities are not separately counted.
- 28 `player_disqualified` events and 28 foul-out replacement substitutions. An insufficient-bench fallback counter is not available.
- 716 assists on 1,125 makes: 63.6% pooled. By shot zone: rim 673, top three 34, midrange nine. By immediate source: DRIVE_KICK 388, OFF_BALL_SCREEN 138, POST 111, POST_KICK_OUT 40, DRIVE_FINISH 29, P&R handler 10.
- 144 turnovers and 132 steals in team totals. Recorded paths: 112 handle turnovers, 20 pass interceptions, and 12 offensive-foul turnovers. These reconcile to the total; other pass/handle subtypes are not separately observed in this run.

## T. Player profiles and role observations

Per-game means below are over five games; rim/mid/top columns are **five-game FGA totals**, not per-game means. Every player had zero recorded wing and corner FGA. Individual game box scores are in the raw JSON; complete creation-source counts can be derived from its shot outcomes.

| Team / player | Min | Pts | FGA | 3PA | FTA | Ast | Reb | Rim | Mid | Top | Most frequent source, five-game FGA |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| CHF Larry Bird | 28.1 | 7.0 | 7.0 | 0.0 | 1.6 | 13.8 | 10.2 | 35 | 0 | 0 | POST 11 |
| CHF Stephon Castle | 25.6 | 59.2 | 52.6 | 0.0 | 7.4 | 5.0 | 8.2 | 263 | 0 | 0 | DRIVE_KICK 123 |
| CHF John Collins | 25.1 | 41.8 | 36.2 | 2.2 | 4.6 | 12.8 | 11.8 | 169 | 1 | 11 | DRIVE_KICK 58 |
| CHF Danny Green | 24.8 | 1.2 | 2.2 | 0.2 | 0.0 | 9.0 | 7.0 | 10 | 0 | 1 | P&R handler 5 |
| CHF Al Harrington | 24.0 | 11.2 | 10.0 | 0.0 | 1.4 | 8.8 | 9.2 | 50 | 0 | 0 | POST 20 |
| CHF Michael Jordan | 20.0 | 38.6 | 30.2 | 0.0 | 5.0 | 7.8 | 9.4 | 151 | 0 | 0 | DRIVE_KICK 42 |
| CHF CJ McCollum | 21.0 | 67.2 | 52.2 | 3.4 | 4.6 | 5.6 | 7.8 | 244 | 0 | 17 | DRIVE_KICK 108 |
| CHF Shaquille O'Neal | 24.1 | 12.8 | 8.6 | 0.0 | 4.6 | 7.2 | 16.6 | 43 | 0 | 0 | POST 37 |
| CHF Detlef Schrempf | 23.8 | 4.8 | 3.8 | 0.4 | 0.8 | 0.8 | 8.4 | 12 | 5 | 2 | P&R handler 7 |
| CHF Cason Wallace | 23.6 | 8.2 | 8.0 | 0.4 | 1.0 | 2.2 | 8.6 | 34 | 4 | 2 | P&R handler 11 |
| KYW Kobe Bryant | 26.5 | 46.8 | 35.8 | 0.0 | 6.2 | 6.6 | 11.0 | 179 | 0 | 0 | P&R handler 46 |
| KYW Luol Deng | 25.8 | 17.8 | 11.0 | 0.2 | 2.6 | 2.0 | 8.0 | 50 | 4 | 1 | DRIVE_KICK 21 |
| KYW Tim Duncan | 24.0 | 42.2 | 32.0 | 0.0 | 9.2 | 13.0 | 8.2 | 159 | 1 | 0 | DRIVE_KICK 79 |
| KYW Craig Ehlo | 25.5 | 11.8 | 9.2 | 0.4 | 3.4 | 4.0 | 10.4 | 44 | 0 | 2 | DRIVE_KICK 21 |
| KYW Eddie Jones | 26.4 | 28.2 | 22.6 | 0.0 | 6.2 | 12.8 | 7.2 | 113 | 0 | 0 | DRIVE_KICK 29 |
| KYW Zach LaVine | 27.2 | 86.8 | 62.6 | 4.2 | 12.6 | 10.0 | 9.6 | 292 | 0 | 21 | DRIVE_KICK 152 |
| KYW Charles Oakley | 24.0 | 5.2 | 5.8 | 0.0 | 1.4 | 8.6 | 15.6 | 29 | 0 | 0 | POST 10 |
| KYW Hakeem Olajuwon | 17.3 | 7.6 | 6.2 | 0.0 | 3.8 | 1.8 | 12.8 | 31 | 0 | 0 | POST 24 |
| KYW Amen Thompson | 19.3 | 11.2 | 8.0 | 0.0 | 1.4 | 8.4 | 6.6 | 40 | 0 | 0 | ISOLATION 18 |
| KYW Bill Walton | 24.0 | 13.6 | 15.2 | 0.0 | 3.8 | 3.0 | 15.4 | 76 | 0 | 0 | POST 67 |

Role red flags include Bird's zero perimeter attempts, highly concentrated attempts by LaVine, Castle and McCollum, and very high individual rim volume. These are observations, not balance changes or conclusions about individual ratings.

## U. Transition versus settled

Event-linked shot releases matched all shot outcomes by team and shooter, but nine proposals could not be assigned confidently to a possession at a period boundary; eight were official FGA. The table excludes those eight attempts. Points are field-goal points only; free-throw points by possession type are not available.

| Type | Possessions | Mean / median duration, s | FGA | Rim FGA | Mid FGA | 3PA | FG points | Actions / possession |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Transition | 661 | ~7.85 / ~7.35 | 713 | 661 | 14 | 38 | 796 | 1.42 |
| Settled | 1,259 | ~8.50 / ~8.00 | 1,375 | 1,355 | 1 | 19 | 1,478 | 1.32 |

Duration values here are approximate combinations of the team-specific figures in D, not pooled medians. Rim shares of linked FGA are 92.7% transition and 98.5% settled.

## V. Shot-clock usage

The decision model's existing bands, measured on the **shot-attempt event at commit**, not release: early >16 seconds 1,467; middle >9–16 seconds 619; late >5–9 seconds eight; very late ≤5 seconds two. These sum to 2,096 FGA. Flight time can shift the recorded clock relative to release.

## W. Technical reconciliation

| Seed | Shot proposals / commits | Rebound proposals / commits | Shooting / non-shooting fouls | FT commits |
|---|---|---|---|---:|
| 8126001 | 438 / 438 | 184 / 184 | 48 / 29 | 107 |
| 8126002 | 439 / 439 | 201 / 201 | 44 / 22 | 86 |
| 8126003 | 426 / 426 | 190 / 190 | 36 / 28 | 74 |
| 8126004 | 444 / 444 | 215 / 215 | 43 / 30 | 89 |
| 8126005 | 442 / 442 | 220 / 220 | 30 / 20 | 52 |
| **Total** | **2,189 / 2,189** | **1,010 / 1,010** | **201 / 129** | **408** |

An independent post-run check confirmed unique nonempty shot and rebound IDs, zero duplicate-shot rejections, one game-final event per game, player and period points equaling team score, event scoring equaling score, outcome FGA and rebounds equaling box totals, foul commits equaling PF, and FT commits equaling FTA. The engine's world invariants also checked ball/possession and active lineups during execution. No natural period-end in-flight continuation was recorded; natural shot-clock in-flight continuations are not separately instrumented.

**Telemetry discrepancy:** in seed 8126003 raw extra-pass catches were CHF 10 / KYW 19, but the possession tracker attributed 11 / 18. Raw ORB reset events totaled CHF 233 / KYW 245; the tracker recorded 232 / 244. The tracker processes batched events around possession/period boundaries, so possession attribution and derived depth are approximate. Nine released-shot proposals also could not be confidently linked to possession intervals. These do not negate the authoritative stat reconciliations, but mean the overall telemetry is **not perfectly reconciled** and should be repaired before relying on precise continuation rates.

## X. Historical comparison

Comparisons are directional only: 8E.1 used 50 games; later checkpoints used five, with changing engine and some telemetry definitions.

| Metric | 8E.1 CHF / KYW | 8E.2 CHF / KYW | 8E.3 CHF / KYW | Clean current CHF / KYW |
|---|---:|---:|---:|---:|
| Possessions/team/game | 340.4 / 340.3 | 199.4 / 199.0 | 198.2 / 198.2 | 192.2 / 191.8 |
| FGA/team/game | 339.7 / 344.2 | 183.6 / 188.2 | 221.4 / 235.4 | 210.8 / 208.4 |
| FGA/possession | 0.998 / 1.012 | 0.921 / 0.946 | 1.117 / 1.188 | 1.097 / 1.087 |
| Possession mean, s | 5.22 / 5.29 | 8.32 / 8.38 | 7.88 / 8.06 | 8.22 / 8.32 |
| Personal fouls/game | 97.8 / 98.9 | 80.2 / 79.2 | 33.0 / 34.4 | 38.8 / 27.2 |
| FTA/game | 152.9 / 153.6 | 112.6 / 118.6 | 41.4 / 42.0 | 31.0 / 50.6 |
| 3PA/game | 0 / 0 | 0.2 / 2.0 | 2.2 / 4.6 | 6.6 / 4.8 |

The pre-8E.4.3 five-game batch is **CONTAMINATED FOR COURT-GEOGRAPHY/BALANCE COMPARISON** and is not used as the primary reference. The 8E.3 tracker reported approximately 90% first-action termination and approximately 1.11 selections/possession; the current all-possession estimates are lower/higher respectively, but action definitions and event-boundary limitations differ. The pre-first-shot check above does not show comparable improvement in initial shot development.

## Y–Z. Red flags and green signals

**Red:** ~192 possessions and ~209–211 FGA per team; settled possessions below nine seconds; 93.6% of sampled first-shot possessions have only one action before that shot; zero organic wing/corner threes; fewer than 10 3PA/team/game; zero normal RESET/BALL_REVERSAL events; all 258 off-ball-screen FGA and all 76 post-kick-out FGA at the rim; no popper/roller catches; ~48 ORB/team/game; 478/481 ORBs triggering resets; high scoring and assists; and the continuation attribution discrepancy.

**Green:** all five games reached FINAL and authoritative identities, scores and stats reconciled; action families are reachable; 133 extra passes occurred naturally; 57 organic top threes occurred; 478 covered-ORB reset events and only three putbacks were recorded; FGA/possession and possessions declined relative to 8E.3; proposal creation-source labels did not all collapse to generic `drive`.

## AA. Basketball verdict

| Area | Classification | Reason |
|---|---|---|
| Pace | STILL REQUIRES STRUCTURAL REPAIR | ~192 possessions/team and ~8.3-second possessions |
| Possession development | STILL REQUIRES STRUCTURAL REPAIR | Very high one-action rate before first shot |
| Shot geography | STILL REQUIRES STRUCTURAL REPAIR | 96.6% rim; no wing/corner threes |
| Three-point creation | STILL REQUIRES STRUCTURAL REPAIR | Some top threes, but 5.7 3PA/team and no side threes |
| Secondary offense | IMPROVING | Actual extra passes and ORB continuations, but no normal reversal and depth attribution is imperfect |
| ORB behavior | STILL REQUIRES STRUCTURAL REPAIR | Putback spam fell, but ORBs and near-universal resets are extreme |
| Fouls | IMPROVING | Far below 8E.1/8E.2, but high and asymmetric |
| Rebounds | STILL REQUIRES STRUCTURAL REPAIR | 101 team rebounds/game combined average per side is excessive |
| Assists | STILL REQUIRES STRUCTURAL REPAIR | ~70–73 per team per game |
| Turnovers | INCONCLUSIVE | Volume is closer to reference context, but five games and extreme pace limit interpretation |
| Scoring | STILL REQUIRES STRUCTURAL REPAIR | 252.0 and 271.2 points/game |

## AB. Recommendation

**STRUCTURAL REPAIR STILL REQUIRED**

Repair the continuation-event attribution and investigate pre-first-shot development, perimeter positioning/creation, and the ORB/reset loop before deciding on expensive telemetry. This is a recommendation only; no repair or subsequent run was started.
