# Clean five-game checkpoint after pass-target repair

**Diagnostic only: five games are not a balance sample. Do not proceed to 50 games on this evidence.**

## Batch and results

The batch used seeds 8126001-8126005, CHF/KYW, authentic 12-minute periods and Real-Time execution. CHF was home in games 1, 3 and 5; KYW in games 2 and 4. The roster preflight matched the prior checkpoint's player IDs; the factory, rules, coaching files and data inputs matched its fingerprints. The same runner and engine state were used for all five games. Before/after hashes of 752 engine, data, runner and protected files matched. No gameplay or balance files were changed for this checkpoint.

Scores below are CHF-KYW. All games ended in regulation.

| Seed | Home | Score | CHF / KYW possessions | CHF / KYW FGA | CHF / KYW FTA | CHF / KYW PF |
|---|---|---:|---:|---:|---:|---:|
| 8126001 | CHF | 270-289 | 197 / 196 | 202 / 207 | 43 / 57 | 44 / 36 |
| 8126002 | KYW | 233-289 | 191 / 191 | 212 / 225 | 29 / 43 | 31 / 25 |
| 8126003 | CHF | 236-244 | 192 / 191 | 197 / 207 | 31 / 40 | 38 / 26 |
| 8126004 | KYW | 258-266 | 191 / 192 | 213 / 213 | 39 / 61 | 42 / 30 |
| 8126005 | CHF | 238-255 | 189 / 189 | 217 / 213 | 23 / 38 | 30 / 25 |

Five games took 956,174 fixed ticks and about 682 seconds wall-clock according to the run log. No sixth game or 50-game suite was run.

## The ten questions

1. **Smarter targeting in authentic play: yes, on the applicable decision path.** There were 297 live `KICK_OUT` decisions immediately followed by `DECISION_PASS` or `EXTRA_PASS` release: 46, 47, 67, 53 and 84 by game. The code dispatches those decisions through the destination-aware target selector; 293 resulted in a matching teammate catch and four did not. The four unmatched release events name defenders as the flight targets. The telemetry does not preserve the candidate scores at selection time, so it cannot quantify whether these choices improved lane clearance or shooting quality. Other pass types, including prescribed drive-and-kick, post-entry and ORB reset passes, do not all use that selector.
2. **Organic wing/corner attempts: no.** Official FGA comprised 2,040 rim, 16 midrange and 50 top threes; there were **zero wing or corner attempts**. The 50 top threes went 29-for-50. Recorded side-catch decisions occurred 315 times: 126 wing and 189 corner. They led to 270 drives and 45 kick-out decisions, not immediate shots. Their median defender gap was 1.76 feet; 271 were classified as heavy contest, and the separate shot-desirability diagnostic marked one desirable. That one selected drive. These counts describe the instrumented catch decisions, not every possible perimeter touch.
3. **First-action termination: no convincing reduction.** Full-possession zero-or-one-action share was 75.56%, compared with approximately 76.04% in the prior checkpoint when its raw `ACTION_SELECTED` events are reconstructed using possession start times. More importantly, among the 1,732 possessions with a recorded shot release, 1,654 (95.50%) reached their first shot on action one, compared with approximately 95.09% under the same reconstruction of the prior sample. Old boundary attribution was imperfect, so the historical comparisons are approximate.
4. **Actions per possession: essentially flat.** This run had 2,495 scoring-action selections / 1,919 possessions = 1.300, versus 2,483 / 1,920 = 1.293 previously. Passes are not counted as new scoring actions. CHF averaged 1.285 and KYW 1.315. Selection totals: drive-and-kick 763; P&R 411; post 411; drive 347; off-ball screen 285; isolation 278.
5. **Possession duration: nearly unchanged.** CHF/KYW pooled means were 8.24 / 8.36 seconds, compared with approximately 8.22 / 8.32 previously. Transition means were 7.67 / 8.12 seconds and settled means 8.54 / 8.51. CHF/KYW possessions per game were 192.0 / 191.8, versus 192.2 / 191.8 previously.
6. **FGA did not consistently fall.** CHF averaged 208.2 FGA/game versus 210.8 before; KYW averaged 213.0 versus 208.4. Combined team mean was 210.6 versus 209.6. FGA per possession was 1.084 / 1.111.
7. **ORB reset continues to suppress immediate putbacks.** There were 500 offensive rebounds, 496 immediate reset events and four immediate putback releases. That is 99.2% reset and 0.8% immediate putback by event trace; 493 reset-pass catches were recorded. However, one of the four putbacks was incorrectly labeled as `DRIVE_KICK`, described below. The offensive-rebound share of resolved rebounds was 500 / 1,041 = 48.0%, still high.
8. **Possession identity and most measured provenance reconcile, but creation sources are not fully trustworthy.** Independently matching every non-inbound completed pass to its catch and every committed shot to its release found no team, player, possession ID, action-number, primary-action or recorded-source mismatches. Those checks cannot establish that a shared source label is semantically correct. In seed 8126004, possession `8126004:233`, Amen Thompson's immediate putback after a missed free throw, `shot:279`, is correctly recorded as `creation=putback` but incorrectly labeled `creation_source=DRIVE_KICK` in both release and outcome. The pending source takes precedence over the putback label. Raw source counts must therefore not be treated as completely accurate.
9. **Fouls and FTA retained their prior improvement, directionally.** CHF/KYW averaged 37.0 / 28.4 PF and 33.0 / 47.8 FTA per game, versus 38.8 / 27.2 PF and 31.0 / 50.6 FTA in the previous five games. Across both teams these were 32.7 PF and 40.4 FTA per team/game, versus 33.0 and 40.8 previously. This remains a small diagnostic sample.
10. **Not fully technically clean.** All five games reached FINAL and passed the runner's existing invariants and authoritative reconciliations, but a post-run semantic audit found **100 completed passes where passer and receiver are the same player**, all `DRIVE_AND_KICK` (6, 25, 19, 28 and 22 by game). The previous checkpoint had 82 such passes, also all drive-and-kick. These are recorded as real pass flights and catches, not just duplicated labels. They are a basketball-logic defect the existing invariant did not detect. The putback source mismatch is a second defect. Neither was detected by the existing stop-on-failure checks during the batch; both were found after Game 5. No repair or tuning was attempted.

## Reconciliation and limitations

- Shot proposals / commits: **2,199 / 2,199**; duplicate-shot rejections: **0**.
- Rebound proposals / commits: **1,041 / 1,041**.
- Shooting / non-shooting foul commits: **205 / 122**, totaling **327**, matching personal fouls.
- Free-throw commits: **404**, matching FTA.
- The independent identity check matched **2,226 non-inbound completed pass outcomes** to catches and **2,199 shot outcomes** to releases. Completed non-inbound pass IDs were all present and unique.
- Raw official FGA creation labels were 2,056 `DRIVE_FINISH`, 29 `DRIVE_KICK`, 11 `EXTRA_PASS`, seven P&R handler and three `PUTBACK`. The `DRIVE_KICK` count includes the mislabeled putback above; matching event and outcome metadata alone does not prove a source is correct.
- Godot exited with code 0 but emitted object/resource-in-use cleanup warnings and errors. The test runner's PASS should not be read as a claim that those cleanup messages or the semantic defects are absent.
- Historical comparisons are directional only. In particular, the prior report counted extra-pass/reversal continuations as actions in some possession-depth figures; this report reconstructs prior `ACTION_SELECTED` events for the comparison above.

## Artifacts and stop

- [Raw checkpoint JSON](phase8e5_clean_five_game_checkpoint.json)
- [Run log](phase8e5_clean_five_game_checkpoint_run.log)
- [Measurement runner](debug/phase8e5_clean_checkpoint.gd)
- [Previous checkpoint report](phase8e4_clean_five_game_checkpoint_report.md)

**Recommendation: do not run the 50-game suite yet.** The self-pass path and stale putback source should be investigated and repaired, and organic side shooting remains absent. This checkpoint makes no balance recommendation and stops here.
