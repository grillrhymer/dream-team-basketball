/* Phase 12.2 — rules facade: one import for engine + adapter + view + tests.
   Usage:
     import * as Rules from "./rules/index.js";   // engine/adapter side
     Rules.describeThrowIn(...), Rules.penaltyApplies(...), ...
   DEV: window.__rules() in watch.js prints flow/ball/clocks/fouls/restart.
*/
export * from "./config.js";
export * from "./clocks.js";
export * from "./spots.js";
export * from "./fouls.js";
export * from "./flow.js";

export const RULEBOOK = Object.freeze({
  edition: "2026-27 Official NBA Playing Rules",
  source: "https://official.nba.com/rulebook/",
  pdf: "https://ak-static.cms.nba.com/wp-content/uploads/sites/4/2026/10/2026-27-Official-NBA-Playing-Rules.pdf",
  consulted: "2026-11-16",
});
