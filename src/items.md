---
title: Reviewed items
toc: false
sql:
  review: ./data/review_items.parquet
  taxonomy: ./data/taxonomy.parquet
---

# Reviewed items

Every reviewed association with both verdicts. Click a facet value to filter; values within a facet combine as *or*, facets combine as *and*, and the counts show what each value would return given the other filters. Click a card to read the claim, the reviewer's note and the curator context.

```js
import {rows} from "./components/charts.js";
import {reviewBrowser} from "./components/review-browser.js";
```

```js
const tax = rows(await sql`SELECT code, code_name, group_name FROM taxonomy ORDER BY code_order`);
const order = {correct: 0, correct_but_weak: 1, partially_correct: 2, incorrect: 3, cannot_judge: 4};
const all = rows(await sql`
  SELECT item_id, series, stratum, kind, loinc_id, loinc_label, result, relation, object_id, object_label, verdict,
         array_to_string(error_codes, '|') AS codes, error_note, weak_link, confidence, jev_verdict,
         round(jev_p_accurate, 2) AS jev_p_accurate, claim, context, derivation
  FROM review WHERE verdict IS NOT NULL ORDER BY series, loinc_label`)
  .map((d) => ({...d, codes: d.codes ? d.codes.split("|") : []}))
  .sort((a, b) => order[b.verdict] - order[a.verdict]);
```

```js
display(reviewBrowser(all, tax));
```
