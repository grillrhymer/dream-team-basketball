/* PFA league identity — original franchises that replace NBA teams as the
   playable/draft-for layer. NBA squads remain ONLY as draft provenance
   (pool keys, stint labels). Frontier 5 live (batch 1/6); 24 teams to go. */
export const PFA = {
  league: "PFA",
  teams: {
    LVH: {
      city: "Las Vegas", name: "High Rollers", division: "Coast",
      colors: ["#111111", "#D4AF37", "#A31324"], // paint, lines, accent
      arena: "The House",
      assets: {
        logo: "src/pfa/logos/lvh.png",
        logoSm: "src/pfa/logos/lvh-256.png",
        court: "src/pfa/courts/LVH.jpg",
        arenaArt: "src/pfa/arenas/lvh.jpg",
      },
    },
    ALK: {
      city: "Alaska", name: "Kodiaks", division: "Frontier",
      colors: ["#081B3A", "#9DDBF5", "#FFFFFF"], // paint, lines, accent
      arena: "The Den",
      assets: {
        logo: "src/pfa/logos/alk.png",
        logoSm: "src/pfa/logos/alk-256.png",
        court: "src/pfa/courts/ALK.jpg",
      },
    },
    DSM: {
      city: "Denver", name: "Summit", division: "Frontier",
      colors: ["#1F6AA5", "#FFFFFF", "#D6A928"], // paint, lines, accent
      arena: "The Peak",
      assets: {
        logo: "src/pfa/logos/dsm.png",
        logoSm: "src/pfa/logos/dsm-256.png",
        court: "src/pfa/courts/DSM.jpg",
      },
    },
    MWF: {
      city: "Minnesota", name: "Whitefangs", division: "Frontier",
      colors: ["#D8DEE5", "#4B9CD3", "#101418"], // paint, lines, accent
      arena: "The Tundra",
      assets: {
        logo: "src/pfa/logos/mwf.png",
        logoSm: "src/pfa/logos/mwf-256.png",
        court: "src/pfa/courts/MWF.jpg",
      },
    },
    SSB: {
      city: "Seattle", name: "Stormbreakers", division: "Frontier",
      colors: ["#13795B", "#102A43", "#BFC7D1"], // paint, lines, accent
      arena: "The Sound",
      assets: {
        logo: "src/pfa/logos/ssb.png",
        logoSm: "src/pfa/logos/ssb-256.png",
        court: "src/pfa/courts/SSB.jpg",
      },
    },
    UTR: {
      city: "Utah", name: "Redrocks", division: "Frontier",
      colors: ["#A33A2B", "#D49A6A", "#172033"], // paint, lines, accent
      arena: "The Canyon",
      assets: {
        logo: "src/pfa/logos/utr.png",
        logoSm: "src/pfa/logos/utr-256.png",
        court: "src/pfa/courts/UTR.jpg",
      },
    },
    HWD: {
      city: "Hollywood", name: "Stardust", division: "Coast",
      colors: ["#111111", "#D4AF37", "#FF4FA3"], // paint, lines, accent
      arena: "The Premiere",
      assets: {
        logo: "src/pfa/logos/hwd.png",
        logoSm: "src/pfa/logos/hwd-256.png",
        court: "src/pfa/courts/HWD.jpg",
      },
    },
    HNL: {
      city: "Honolulu", name: "Tide", division: "Coast",
      colors: ["#167AA3", "#FF7F66", "#2AAE9B"], // paint, lines, accent
      arena: "The Reef",
      assets: {
        logo: "src/pfa/logos/hnl.png",
        logoSm: "src/pfa/logos/hnl-256.png",
        court: "src/pfa/courts/HNL.jpg",
      },
    },
    SDB: {
      city: "San Diego", name: "Breakers", division: "Coast",
      colors: ["#1769AA", "#33C7C9", "#F47A3C"], // paint, lines, accent
      arena: "The Coast",
      assets: {
        logo: "src/pfa/logos/sdb.png",
        logoSm: "src/pfa/logos/sdb-256.png",
        court: "src/pfa/courts/SDB.jpg",
      },
    },
    SAF: {
      city: "Santa Fe", name: "Spirits", division: "Coast",
      colors: ["#39A6A3", "#B65A3A", "#F2E6C8"], // paint, lines, accent
      arena: "The Mesa",
      assets: {
        logo: "src/pfa/logos/saf.png",
        logoSm: "src/pfa/logos/saf-256.png",
        court: "src/pfa/courts/SAF.jpg",
      },
    },
    AFB: {
      city: "Atlanta", name: "Firebirds", division: "South",
      colors: ["#B51E2E", "#D7A72C", "#111111"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/afb.png",
        logoSm: "src/pfa/logos/afb-256.png",
        court: "src/pfa/courts/AFB.jpg",
      },
    },
    MVW: {
      city: "Miami", name: "Vicewave", division: "South",
      colors: ["#46E0D0", "#FF4FA3", "#101530"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/mvw.png",
        logoSm: "src/pfa/logos/mvw-256.png",
        court: "src/pfa/courts/MVW.jpg",
      },
    },
    NSH: {
      city: "Nashville", name: "Sound", division: "South",
      colors: ["#111111", "#D4AF37", "#E32636"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/nsh.png",
        logoSm: "src/pfa/logos/nsh-256.png",
        court: "src/pfa/courts/NSH.jpg",
      },
    },
    NOV: {
      city: "New Orleans", name: "Voodoo", division: "South",
      colors: ["#432067", "#078B61", "#D4AF37"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/nov.png",
        logoSm: "src/pfa/logos/nov-256.png",
        court: "src/pfa/courts/NOV.jpg",
      },
    },
    TPA: {
      city: "Tampa", name: "Tempest", division: "South",
      colors: ["#234B73", "#BFC7D1", "#26D9E8"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/tpa.png",
        logoSm: "src/pfa/logos/tpa-256.png",
        court: "src/pfa/courts/TPA.jpg",
      },
    },
    RBL: {
      city: "Boston", name: "Rebellion", division: "East",
      colors: ["#0B1F3A", "#A32035", "#F3E7CE"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/rbl.png",
        logoSm: "src/pfa/logos/rbl-256.png",
        court: "src/pfa/courts/RBL.jpg",
      },
    },
    NJV: {
      city: "New Jersey", name: "Voltage", division: "East",
      colors: ["#087CFF", "#111111", "#FFD21E"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/njv.png",
        logoSm: "src/pfa/logos/njv-256.png",
        court: "src/pfa/courts/NJV.jpg",
      },
    },
    NYE: {
      city: "New York", name: "Empire", division: "East",
      colors: ["#111111", "#D4AF37", "#FFFFFF"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/nye.png",
        logoSm: "src/pfa/logos/nye-256.png",
        court: "src/pfa/courts/NYE.jpg",
      },
    },
    PHF: {
      city: "Philadelphia", name: "Foundry", division: "East",
      colors: ["#6B1E2D", "#B08D57", "#333333"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/phf.png",
        logoSm: "src/pfa/logos/phf-256.png",
        court: "src/pfa/courts/PHF.jpg",
      },
    },
    PVD: {
      city: "Providence", name: "Anchors", division: "East",
      colors: ["#0B2345", "#B08D57", "#F2E6C9"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/pvd.png",
        logoSm: "src/pfa/logos/pvd-256.png",
        court: "src/pfa/courts/PVD.jpg",
      },
    },
    CHF: {
      city: "Chicago", name: "Forge", division: "Midwest",
      colors: ["#292929", "#F56A1A", "#A7ADB3"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/chf.png",
        logoSm: "src/pfa/logos/chf-256.png",
        court: "src/pfa/courts/CHF.jpg",
      },
    },
    DHP: {
      city: "Detroit", name: "Horsepower", division: "Midwest",
      colors: ["#3E4348", "#C8102E", "#FFFFFF"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/dhp.png",
        logoSm: "src/pfa/logos/dhp-256.png",
        court: "src/pfa/courts/DHP.jpg",
      },
    },
    KYW: {
      city: "Kentucky", name: "Wild", division: "Midwest",
      colors: ["#123F8C", "#F4F7FA", "#111827"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/kyw.png",
        logoSm: "src/pfa/logos/kyw-256.png",
        court: "src/pfa/courts/KYW.jpg",
      },
    },
    MNW: {
      city: "Milwaukee", name: "Northwoods", division: "Midwest",
      colors: ["#174A2A", "#B46A3C", "#F1E5C8"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/mnw.png",
        logoSm: "src/pfa/logos/mnw-256.png",
        court: "src/pfa/courts/MNW.jpg",
      },
    },
    TGC: {
      city: "Toledo", name: "Glass City", division: "Midwest",
      colors: ["#7EDAF2", "#111111", "#BBC3CC"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/tgc.png",
        logoSm: "src/pfa/logos/tgc-256.png",
        court: "src/pfa/courts/TGC.jpg",
      },
    },
    DLO: {
      city: "Dallas", name: "Outlaws", division: "Texas",
      colors: ["#111111", "#B87333", "#D9C29C"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/dlo.png",
        logoSm: "src/pfa/logos/dlo-256.png",
        court: "src/pfa/courts/DLO.jpg",
      },
    },
    ARL: {
      city: "Arlin", name: "Longhorns", division: "Texas",
      colors: ["#111827", "#C75B12", "#E8D6B0"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/arl.png",
        logoSm: "src/pfa/logos/arl-256.png",
        court: "src/pfa/courts/ARL.jpg",
      },
    },
    MPH: {
      city: "Memphis", name: "Pharaohs", division: "Texas",
      colors: ["#111111", "#C5A253", "#2AA6A4"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/mph.png",
        logoSm: "src/pfa/logos/mph-256.png",
        court: "src/pfa/courts/MPH.jpg",
      },
    },
    OCT: {
      city: "Oklahoma City", name: "Twisters", division: "Texas",
      colors: ["#53565A", "#F47A38", "#168A8D"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/oct.png",
        logoSm: "src/pfa/logos/oct-256.png",
        court: "src/pfa/courts/OCT.jpg",
      },
    },
    SAV: {
      city: "San Antonio", name: "Vaqueros", division: "Texas",
      colors: ["#111111", "#C8A77A", "#2D9C9C"], // paint, lines, accent
      arena: null, // division sheet pending
      assets: {
        logo: "src/pfa/logos/sav.png",
        logoSm: "src/pfa/logos/sav-256.png",
        court: "src/pfa/courts/SAV.jpg",
      },
    },
  },
  // Playable-slot replacements: NBA abbr -> PFA code. Applied ONLY to the
  // franchise lists (pick grid + CPU fields). The draft pool, stint labels,
  // and history provenance keep the original NBA codes.
  // Batch 6 (Texas): direct city matches (DAL/HOU/SAS) + Memphis->TOR
  // and OKC->WAS (both arbitrary — veto welcome). League is now 30/30 PFA.
  slotSwap: { LAC: "LVH", DEN: "DSM", MIN: "MWF", UTA: "UTR", POR: "SSB", OKC: "ALK",
    LAL: "HWD", SAC: "SDB", GSW: "HNL", PHO: "SAF",
    ATL: "AFB", MIA: "MVW", MEM: "NSH", NOP: "NOV", ORL: "TPA",
    BOS: "RBL", BRK: "NJV", NYK: "NYE", PHI: "PHF", CHO: "PVD",
    CHI: "CHF", DET: "DHP", MIL: "MNW", IND: "KYW", CLE: "TGC",
    DAL: "DLO", HOU: "ARL", SAS: "SAV", TOR: "MPH", WAS: "OCT" },
};

export function pfaTeam(abbr) {
  return (abbr && PFA.teams[abbr]) || null;
}
/* Franchise list with PFA replacements applied (slot count unchanged). */
export function franchiseCodes(codes) {
  return codes.map((c) => PFA.slotSwap[c] || c);
}
export function pfaLogo(abbr) {
  const t = pfaTeam(abbr);
  return t ? t.assets.logoSm : null;
}
export function pfaBackdrop(abbr) {
  const t = pfaTeam(abbr);
  return t ? t.assets.arenaArt : null;
}
export function pfaCourt(abbr) {
  const t = pfaTeam(abbr);
  return t ? t.assets.court : null;
}
/* Floor rule: first listed team with a PFA record wins, else null (caller
   keeps the default court). The floor is the standard court with that team's
   full logo centered on it — the per-team full-court overlay renders under
   src/pfa/courts/ are NOT used. */
export function pickFloor(aAbbr, bAbbr) {
  const t = pfaTeam(aAbbr) || pfaTeam(bAbbr);
  return t ? { base: null, logo: t.assets.logo } : null;
}
