-- Topic pages: everything each source or method records that points at a diabetes or a
-- hypertension term, and a review sample of it. Run after 03_build.sql.
--   duckdb -c ".read pipeline/06_topics.sql"
--
-- A topic is a set of root terms and everything below them in MONDO or HPO. "disease" roots are
-- the condition itself; "phenotype" roots are its hallmark laboratory or measurement findings.
--
-- Outputs
--   src/data/topic_terms.parquet   every term in a topic, with its root
--   src/data/topic_links.parquet   one row per association into a topic, all sources and the 2-hop
--   review/topic_items.{parquet,jsonl}   links drawn for review that the main sample did not cover

CREATE OR REPLACE TEMP TABLE roots AS SELECT * FROM (VALUES
  ('diabetes', 'MONDO:0005015', 'disease'),      -- diabetes mellitus
  ('diabetes', 'HP:0000819',    'disease'),      -- Diabetes mellitus
  ('diabetes', 'HP:0003074',    'phenotype'),    -- Hyperglycemia
  ('diabetes', 'HP:0040217',    'phenotype'),    -- Elevated hemoglobin A1c
  ('diabetes', 'HP:0001952',    'phenotype'),    -- Glucose intolerance
  ('diabetes', 'HP:0000855',    'phenotype'),    -- Insulin resistance
  ('diabetes', 'HP:0003076',    'phenotype'),    -- Glycosuria
  ('hypertension', 'MONDO:0005044', 'disease'),  -- hypertensive disorder
  ('hypertension', 'HP:0032263',    'phenotype') -- Increased blood pressure (includes Hypertension)
) t(topic, root_id, role);

CREATE OR REPLACE TEMP TABLE nodes AS SELECT * FROM 'data/raw/kg_nodes.parquet';
CREATE OR REPLACE TEMP TABLE closure AS SELECT * FROM 'data/raw/kg_closure.parquet';

-- A term below both a disease root and a phenotype root (HP "Diabetes mellitus" sits under
-- "Glucose intolerance") counts as the disease.
CREATE OR REPLACE TEMP TABLE topic_terms AS
WITH hit AS (
  SELECT r.topic, c.subject_id AS term_id, r.root_id, r.role,
         row_number() OVER (PARTITION BY r.topic, c.subject_id ORDER BY (r.role = 'disease') DESC, r.root_id) AS rn
  FROM roots r JOIN closure c ON c.object_id = r.root_id)
SELECT h.topic, h.term_id, n.name AS term_label, h.root_id, rn.name AS root_label, h.role,
       CASE
         WHEN h.topic <> 'hypertension' THEN NULL
         WHEN EXISTS (SELECT 1 FROM closure k WHERE k.subject_id = h.term_id AND k.object_id = 'MONDO:0005149') THEN 'Pulmonary'
         WHEN EXISTS (SELECT 1 FROM closure k WHERE k.subject_id = h.term_id AND k.object_id = 'HP:0001409') THEN 'Portal'
         WHEN EXISTS (SELECT 1 FROM closure k WHERE k.subject_id = h.term_id AND k.object_id IN ('MONDO:0005081', 'MONDO:0008585')) THEN 'Pregnancy'
         WHEN h.term_id = 'MONDO:0009468' THEN 'Intracranial'
         ELSE 'Systemic'
       END AS subgroup
FROM hit h LEFT JOIN nodes n ON n.id = h.term_id LEFT JOIN nodes rn ON rn.id = h.root_id
WHERE h.rn = 1;

COPY (SELECT * FROM topic_terms ORDER BY topic, role, term_id) TO 'src/data/topic_terms.parquet' (FORMAT parquet);

CREATE OR REPLACE TEMP TABLE a AS SELECT * FROM 'src/data/assertions.parquet';
CREATE OR REPLACE TEMP TABLE repo_pairs AS SELECT DISTINCT loinc_id, object_id FROM a WHERE source = 'legacy';
CREATE OR REPLACE TEMP TABLE hop_paths AS
SELECT loinc_id, mondo_id,
       list({'phenotype': hp_label, 'hp_id': hp_id, 'result_direction': result_direction,
             'frequency_in_disease': freq_tier, 'diseases_with_this_phenotype': hp_n_diseases,
             'd2p_source': d2p_source} ORDER BY hp_id) AS paths,
       string_agg(DISTINCT hp_label, '; ' ORDER BY hp_label) AS via
FROM 'src/data/twohop_paths.parquet' GROUP BY loinc_id, mondo_id;

CREATE OR REPLACE TEMP TABLE links AS
-- curated sources; loinc2hpo edges in the KG that repeat a row of the repo are not listed twice
SELECT t.topic,
       CASE WHEN a.source = 'legacy' THEN 'Legacy loinc2hpo'
            WHEN a.source = 'kg_loinc2hpo' THEN 'KG loinc2hpo, absent from repo'
            WHEN a.source = 'bonobo_imported' THEN 'BONOBO imported'
            WHEN a.source = 'bonobo_new' THEN 'BONOBO new'
            ELSE 'DisMech' END AS method,
       a.assertion_id AS item_id, a.source,
       CASE a.object_type WHEN 'HP' THEN 'loinc_to_phenotype' ELSE 'loinc_to_disease' END AS kind,
       a.loinc_id, a.loinc_label, a.object_id, a.object_label, a.object_type, t.role, t.root_label, t.subgroup,
       a.relation, array_to_string(a.outcomes, ', ') AS result,
       CASE
         WHEN a.object_type = 'HP' AND a.relation = 'INDICATES' THEN
           'A result of [' || array_to_string(a.outcomes, ', ') || '] on this test indicates the phenotype "' || a.object_label || '".'
         WHEN a.object_type = 'HP' THEN
           'A result of [' || array_to_string(a.outcomes, ', ') || '] on this test ' || lower(replace(a.relation, '_', ' ')) || ' the phenotype "' || a.object_label || '".'
         WHEN a.source = 'dismech' THEN
           'This test is ' || CASE a.relation WHEN 'BIOMARKER' THEN 'a biomarker measured in' WHEN 'DIAGNOSTIC_TEST' THEN 'a test used in diagnosing' ELSE 'a diagnostic test and biomarker for' END
           || ' the disease "' || a.object_label || '"' || CASE WHEN len(a.outcomes) > 0 THEN ' (expected result: ' || array_to_string(a.outcomes, ', ') || ')' ELSE '' END || '.'
         ELSE 'A result of [' || array_to_string(a.outcomes, ', ') || '] on this test ' || lower(replace(a.relation, '_', ' ')) || ' the disease "' || a.object_label || '".'
       END AS claim,
       a.context, NULL::VARCHAR AS via, NULL::JSON AS derivation,
       NULL::VARCHAR AS freq_tier, NULL::BOOLEAN AS passes_strict_filter, NULL::BOOLEAN AS first_hop_in_repo,
       -- curated links are reviewed term by term, so a term with hundreds of near-identical codes is sampled
       a.object_id AS review_stratum
FROM a JOIN topic_terms t ON t.term_id = a.object_id
WHERE NOT (a.source = 'kg_loinc2hpo' AND EXISTS (SELECT 1 FROM repo_pairs r WHERE r.loinc_id = a.loinc_id AND r.object_id = a.object_id))
UNION ALL BY NAME
SELECT t.topic, '2-hop inference' AS method, p.assertion_id AS item_id, 'kg_2hop' AS source, 'loinc_to_disease' AS kind,
       p.loinc_id, p.loinc_label, p.mondo_id AS object_id, p.mondo_label AS object_label, 'MONDO' AS object_type, t.role, t.root_label, t.subgroup,
       'ASSOCIATED_WITH' AS relation, array_to_string(p.result_directions, ', ') AS result,
       'An abnormal result (' || array_to_string(p.result_directions, ' or ') || ') on this test is associated with the disease "' || p.mondo_label || '".' AS claim,
       NULL AS context, h.via, to_json(h.paths) AS derivation,
       p.best_freq_tier AS freq_tier, p.v_specific_and_freq AS passes_strict_filter, p.first_hop_in_repo,
       CASE WHEN p.v_specific_and_freq THEN 'passes strict filter' ELSE 'outside strict filter' END AS review_stratum
FROM 'src/data/twohop_pairs.parquet' p JOIN topic_terms t ON t.term_id = p.mondo_id
JOIN hop_paths h ON h.loinc_id = p.loinc_id AND h.mondo_id = p.mondo_id;

COPY (SELECT * EXCLUDE (claim, context, derivation), claim, context, derivation::VARCHAR AS derivation
      FROM links ORDER BY topic, method, object_label, loinc_label)
TO 'src/data/topic_links.parquet' (FORMAT parquet);

-- Review draw. Per topic, method and stratum: up to 12 curated links per target term, up to 30
-- inferred pairs on each side of the strict filter. Hash order, so it repeats. Items the main
-- review already judged keep that verdict and are not drawn again.
CREATE OR REPLACE MACRO pick(id) AS md5('topic-review-2026-12|' || id);
CREATE OR REPLACE TEMP TABLE drawn AS
SELECT * FROM links
QUALIFY row_number() OVER (PARTITION BY topic, method, review_stratum ORDER BY pick(item_id))
        <= CASE WHEN method = '2-hop inference' THEN 30 ELSE 12 END;

CREATE OR REPLACE TEMP TABLE topic_items AS
SELECT DISTINCT ON (item_id) item_id, source, topic || ' · ' || method || ' · ' || review_stratum AS stratum, kind,
       loinc_id, loinc_label, object_id, object_label, relation, result, claim, context, derivation
FROM drawn WHERE item_id NOT IN (SELECT item_id FROM 'review/items.parquet');

COPY (SELECT * FROM topic_items ORDER BY pick(item_id)) TO 'review/topic_items.parquet' (FORMAT parquet);
COPY (SELECT * FROM topic_items ORDER BY pick(item_id)) TO 'review/topic_items.jsonl' (FORMAT json);

SELECT topic, method, count(*) AS links, count(DISTINCT loinc_id) AS loinc_codes, count(DISTINCT object_id) AS terms,
       count(*) FILTER (item_id IN (SELECT item_id FROM drawn)) AS drawn
FROM links GROUP BY ALL ORDER BY 1, 2;
SELECT count(*) AS new_items_to_review FROM topic_items;
