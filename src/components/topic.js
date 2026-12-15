import * as Plot from "npm:@observablehq/plot";
import {pct} from "./charts.js";

export const METHODS = ["Legacy loinc2hpo", "KG loinc2hpo, absent from repo", "BONOBO imported", "BONOBO new", "DisMech", "2-hop inference"];
export const METHOD_SHORT = {
  "Legacy loinc2hpo": "Legacy",
  "KG loinc2hpo, absent from repo": "KG only",
  "BONOBO imported": "BONOBO imp.",
  "BONOBO new": "BONOBO new",
  "DisMech": "DisMech",
  "2-hop inference": "2-hop"
};

export const TOPICS = {
  diabetes: {
    name: "Diabetes",
    scope: "A link counts when its target is diabetes mellitus or any disease below it in MONDO, the HPO term Diabetes mellitus and its children, or one of the hallmark findings: hyperglycemia, elevated hemoglobin A1c, glucose intolerance, insulin resistance, glycosuria."
  },
  hypertension: {
    name: "Hypertension",
    scope: "A link counts when its target is hypertensive disorder or any disease below it in MONDO, or the HPO term Increased blood pressure and its children (Hypertension, elevated systolic or diastolic pressure). MONDO files pulmonary, portal, intracranial and pregnancy hypertension under the same parent, so they are included and labelled."
  }
};

/**
 * Stratum-weighted verdict shares per method.
 * strata: [{method, review_stratum, links, reviewed}], counts: [{method, review_stratum, verdict, n}]
 * Returns rows for verdictBars({weighted: true}) plus a per-method summary.
 */
export function weightedVerdicts(strata, counts) {
  const out = [], summary = [];
  for (const method of METHODS) {
    const ss = strata.filter((s) => s.method === method);
    const links = ss.reduce((a, s) => a + s.links, 0);
    const reviewed = ss.reduce((a, s) => a + s.reviewed, 0);
    summary.push({method, links, reviewed});
    const covered = ss.filter((s) => s.reviewed > 0);
    const base = covered.reduce((a, s) => a + s.links, 0);
    if (!base) continue;
    const share = new Map();
    for (const s of covered) {
      for (const c of counts.filter((c) => c.method === method && c.review_stratum === s.review_stratum)) {
        share.set(c.verdict, (share.get(c.verdict) ?? 0) + (s.links * c.n) / s.reviewed / base);
      }
    }
    for (const [verdict, v] of share) out.push({group: method, verdict, share: v, n_group: links});
  }
  return {bars: out, summary};
}

/** Target term x method grid of link counts. */
export function termMatrix(cells, {width, title, subtitle} = {}) {
  const totals = new Map();
  for (const c of cells) totals.set(c.term, (totals.get(c.term) ?? 0) + c.links);
  const role = new Map(cells.map((c) => [c.term, c.role]));
  const terms = [...totals.keys()].sort((a, b) => (role.get(a) === role.get(b) ? totals.get(b) - totals.get(a) : role.get(a) === "phenotype" ? -1 : 1));
  const marginLeft = Math.round(Math.min(340, Math.max(150, width * 0.4)));
  const clip = (d) => (d.length * 6.1 > marginLeft ? d.slice(0, Math.floor(marginLeft / 6.1) - 1) + "…" : d);
  return Plot.plot({
    title, subtitle, width, height: 70 + 24 * terms.length, marginLeft, marginTop: 40, marginRight: 10,
    x: {domain: METHODS.map((m) => METHOD_SHORT[m]), axis: "top", label: null, tickSize: 0},
    y: {domain: terms, label: null, tickSize: 0, tickFormat: clip},
    color: {type: "log", range: ["#cde2fb", "#0d366b"], legend: true, label: "Links"},
    marks: [
      Plot.cell(cells, {x: (d) => METHOD_SHORT[d.method], y: "term", fill: "links", inset: 1, rx: 3,
        channels: {Term: "term", Method: "method", Links: "links", "LOINC codes": "loinc_codes"}, tip: {format: {x: false, y: false, fill: false}}}),
      Plot.text(cells, {x: (d) => METHOD_SHORT[d.method], y: "term", text: (d) => d.links.toLocaleString("en-US"), fill: (d) => (d.links >= 40 ? "white" : "#0b0b0b"), fontSize: 11})
    ]
  });
}

/** Error code x method grid: share of that method's reviewed links carrying the code. */
export function errorMatrix(cells, codes, {width, title, subtitle} = {}) {
  const used = codes.filter((c) => cells.some((d) => d.code_name === c));
  const methods = METHODS.filter((m) => cells.some((d) => d.method === m));
  return Plot.plot({
    title, subtitle, width, height: 70 + 26 * used.length, marginLeft: Math.round(Math.min(280, Math.max(150, width * 0.4))), marginTop: 40, marginRight: 10,
    x: {domain: methods.map((m) => METHOD_SHORT[m]), axis: "top", label: null, tickSize: 0},
    y: {domain: used, label: null, tickSize: 0},
    color: {type: "linear", range: ["#cde2fb", "#0d366b"], domain: [0, 0.5], clamp: true, legend: true, label: "Share of reviewed links", tickFormat: "%"},
    marks: [
      Plot.cell(cells, {x: (d) => METHOD_SHORT[d.method], y: "code_name", fill: "share", inset: 1, rx: 3,
        channels: {Error: "code_name", Method: "method", Links: "items", Reviewed: "reviewed"}, tip: {format: {x: false, y: false, fill: (d) => pct(d, 1)}}}),
      Plot.text(cells, {x: (d) => METHOD_SHORT[d.method], y: "code_name", text: (d) => `${d.items} · ${pct(d.share)}`, fill: (d) => (d.share > 0.25 ? "white" : "#0b0b0b"), fontSize: 11})
    ]
  });
}
