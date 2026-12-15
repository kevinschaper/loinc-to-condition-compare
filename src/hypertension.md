---
title: Hypertension
toc: false
sql:
  links: ./data/topic_links.parquet
  review: ./data/topic_review.parquet
  errors: ./data/topic_errors.parquet
  terms: ./data/topic_terms.parquet
  taxonomy: ./data/taxonomy.parquet
---

```js
const TOPIC = "hypertension";
```

```js
import {rows, verdictBars, tile, pct} from "./components/charts.js";
import {METHODS, METHOD_SHORT, TOPICS, weightedVerdicts, termMatrix, errorMatrix} from "./components/topic.js";
import {reviewBrowser} from "./components/review-browser.js";
```

# ${TOPICS[TOPIC].name}: what each source connects to it

${TOPICS[TOPIC].scope}

```js
const strata = rows(await sql`
  SELECT l.method, l.review_stratum, count(*)::INT AS links, count(r.verdict)::INT AS reviewed
  FROM links l LEFT JOIN review r USING (item_id) WHERE l.topic = ${TOPIC} GROUP BY ALL`);
const counts = rows(await sql`
  SELECT l.method, l.review_stratum, r.verdict, count(*)::INT AS n
  FROM links l JOIN review r USING (item_id) WHERE l.topic = ${TOPIC} GROUP BY ALL`);
const size = rows(await sql`
  SELECT method, count(*)::INT AS links, count(DISTINCT loinc_id)::INT AS loinc_codes, count(DISTINCT object_id)::INT AS terms
  FROM links WHERE topic = ${TOPIC} GROUP BY ALL`);
const matrix = rows(await sql`
  SELECT method, object_label || CASE WHEN subgroup IS NOT NULL AND subgroup <> 'Systemic' THEN ' (' || lower(subgroup) || ')' ELSE '' END AS term,
         any_value(role) AS role, count(*)::INT AS links, count(DISTINCT loinc_id)::INT AS loinc_codes
  FROM links WHERE topic = ${TOPIC} GROUP BY ALL`);
const errCells = rows(await sql`
  WITH rv AS (SELECT l.method, count(DISTINCT l.item_id)::INT AS reviewed FROM links l JOIN review r USING (item_id) WHERE l.topic = ${TOPIC} GROUP BY 1)
  SELECT l.method, e.code_name, count(DISTINCT e.item_id)::INT AS items, rv.reviewed, count(DISTINCT e.item_id) / rv.reviewed::DOUBLE AS share
  FROM errors e JOIN (SELECT DISTINCT item_id, method FROM links WHERE topic = ${TOPIC}) l USING (item_id) JOIN rv USING (method)
  GROUP BY l.method, e.code_name, rv.reviewed`);
const tax = rows(await sql`SELECT code, code_name, group_name FROM taxonomy ORDER BY code_order`);
const {bars, summary} = weightedVerdicts(strata, counts);
const sizeOf = (m) => size.find((d) => d.method === m);
```

<div class="grid grid-cols-3">
  ${METHODS.map((m) => {
    const s = sizeOf(m), rv = summary.find((d) => d.method === m);
    return tile(m, s ? s.links.toLocaleString("en-US") : "0", s ? `${s.loinc_codes.toLocaleString("en-US")} LOINC codes · ${s.terms} target terms · ${rv.reviewed} reviewed` : "nothing recorded for this topic");
  })}
</div>

A link is one LOINC code and one target term. The 2-hop count is every inferred test–disease pair with negated and 0% edges left out; loinc2hpo edges in monarch-kg that repeat a row of the repository are counted once, under Legacy.

## Where the links point

<div class="card">${resize((width) => termMatrix(matrix, {
  width, title: "Links by target term and source",
  subtitle: "Hallmark findings first, then diseases. Blank cells mean the source records nothing for that term."
}))}</div>

## How the links hold up

<div class="card">${resize((width) => verdictBars(bars, {
  width, groups: METHODS.filter((m) => bars.some((b) => b.group === m)), weighted: true,
  title: "Estimated verdict mix by source",
  subtitle: "Reviewed links, weighted back to all of that source's links for this topic. n is the number of links, not the number reviewed.",
  note: "Reviewed: " + summary.filter((d) => d.links).map((d) => `${METHOD_SHORT[d.method]} ${d.reviewed} of ${d.links.toLocaleString("en-US")}`).join(" · ") + ". Small sources were reviewed in full; large ones were sampled per target term, and the 2-hop on each side of the strict filter."
}))}</div>

<div class="card">${errCells.length ? resize((width) => errorMatrix(errCells, tax.map((t) => t.code_name), {
  width, title: "Error codes by source",
  subtitle: "Reviewed links carrying each code, and their share of that source's reviewed links. A link can carry several codes."
})) : "No reviewed link carries an error code."}</div>

## Tests each source uses

```js
const tests = rows(await sql`
  SELECT loinc_id, any_value(loinc_label) AS test, method, count(*)::INT AS links
  FROM links WHERE topic = ${TOPIC} GROUP BY loinc_id, method`);
const byTest = Array.from(Map.groupBy(tests, (d) => d.loinc_id), ([loinc_id, g]) => {
  const o = {loinc_id, test: g[0].test, sources: g.length, curated: g.filter((d) => d.method !== "2-hop inference").length};
  for (const m of METHODS) o[m] = g.find((d) => d.method === m)?.links ?? null;
  return o;
}).sort((a, b) => b.curated - a.curated || b.sources - a.sources || a.test.localeCompare(b.test));
const shown = METHODS.filter((m) => sizeOf(m));
const testSearch = view(Inputs.search(byTest, {placeholder: "Search tests…", columns: ["test", "loinc_id"]}));
```

<div class="card" style="padding:0">${Inputs.table(testSearch, {
  columns: ["test", "loinc_id", ...shown],
  header: {test: "Test", loinc_id: "LOINC", ...Object.fromEntries(shown.map((m) => [m, METHOD_SHORT[m]]))},
  format: Object.fromEntries(shown.map((m) => [m, (d) => d ?? ""])),
  width: {test: 330, loinc_id: 110}, select: false, rows: 14
})}</div>

Number of target terms in this topic each source links the test to. Tests used by more than one curated source come first.

## Reviewed links

```js
const reviewed = rows(await sql`
  SELECT l.item_id, l.method AS series, l.review_stratum AS stratum, l.kind, l.loinc_id, l.loinc_label, l.result, l.relation, l.object_id, l.object_label,
         r.verdict, array_to_string(r.error_codes, '|') AS codes, r.error_note, r.weak_link, r.confidence, r.jev_verdict,
         round(r.jev_p_accurate, 2) AS jev_p_accurate, l.claim, l.context, l.derivation
  FROM links l JOIN review r USING (item_id) WHERE l.topic = ${TOPIC} ORDER BY l.method, l.loinc_label`)
  .map((d) => ({...d, codes: d.codes ? d.codes.split("|") : []}));
```

```js
display(reviewBrowser(reviewed, tax, {seriesOrder: METHODS, termFacet: true, noun: "reviewed links"}));
```

## Every link

```js
const every = rows(await sql`
  SELECT l.method, l.loinc_label AS test, l.loinc_id, l.object_label AS term, l.result, coalesce(l.via, '') AS via, coalesce(r.verdict, '') AS verdict
  FROM links l LEFT JOIN review r USING (item_id) WHERE l.topic = ${TOPIC} ORDER BY (l.method = '2-hop inference'), l.method, l.object_label, l.loinc_label`);
const everySearch = view(Inputs.search(every, {placeholder: "Search every link…"}));
```

<div class="card" style="padding:0">${Inputs.table(everySearch, {
  columns: ["method", "test", "term", "result", "via", "verdict"],
  header: {method: "Source", test: "Test", term: "Target term", result: "Result", via: "Via phenotype (2-hop)", verdict: "Verdict"},
  format: {verdict: (d) => d.replaceAll("_", " ")},
  width: {method: 130, test: 260, term: 200, result: 80, via: 200, verdict: 110}, layout: "fixed", select: false, rows: 16
})}</div>
