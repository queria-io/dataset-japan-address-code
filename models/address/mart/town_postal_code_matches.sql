{{ config(materialized='ephemeral') }}
-- 町字と郵便番号の町域を名前で突き合わせる (町字マスタの郵便番号の有無によらず全町字)。
-- town_postal_codes が使い、町字マスタに郵便番号がある町字は答え合わせ (tests/town_postal_code_accuracy.sql) に使う。
-- 大字・町の無い小字だけの町字 (松本市の「芳川平田」など) は小字の名前で突き合わせる
WITH town AS (
    SELECT local_government_code, street_address_id, any_value(coalesce(larger_section_town, small_administrative_unit)) AS larger_section_town
    FROM {{ ref('stg_address_br__town') }}
    GROUP BY local_government_code, street_address_id
),
named AS (
    SELECT local_government_code, street_address_id, {{ town_name_normalize('larger_section_town') }} AS name
    FROM town
),
zip AS (
    SELECT DISTINCT local_government_code, postal_code, {{ town_name_normalize("regexp_replace(town, '（.*$', '')") }} AS name
    FROM {{ ref('stg_zipcode__zipcode') }}
    -- 「以下に掲載がない場合」「中津市の次に番地がくる場合」は市区町村全体の郵便番号なので名前の突き合わせに使わない
    WHERE town <> '以下に掲載がない場合' AND NOT ends_with(town, '次に番地がくる場合')
        AND NOT regexp_matches(town, '（.*階.*）$')
),
exact AS (
    SELECT t.local_government_code, t.street_address_id, z.postal_code, 'name' AS match_type
    FROM named t
    JOIN zip z USING (local_government_code, name)
),
prefix AS (
    SELECT t.local_government_code, t.street_address_id, z.postal_code, 'prefix' AS match_type
    FROM named t
    JOIN zip z ON z.local_government_code = t.local_government_code AND length(z.name) >= 2 AND starts_with(t.name, z.name)
    WHERE NOT EXISTS (SELECT 1 FROM exact e WHERE e.local_government_code = t.local_government_code AND e.street_address_id = t.street_address_id)
    QUALIFY rank() OVER (PARTITION BY t.local_government_code, t.street_address_id ORDER BY length(z.name) DESC) = 1
),
sub AS (
    SELECT t.local_government_code, t.street_address_id, any_value(z.postal_code) AS postal_code, 'sub' AS match_type
    FROM named t
    JOIN zip z ON z.local_government_code = t.local_government_code AND length(t.name) >= 2 AND starts_with(z.name, t.name)
    WHERE NOT EXISTS (SELECT 1 FROM exact e WHERE e.local_government_code = t.local_government_code AND e.street_address_id = t.street_address_id)
        AND NOT EXISTS (SELECT 1 FROM prefix e WHERE e.local_government_code = t.local_government_code AND e.street_address_id = t.street_address_id)
    GROUP BY t.local_government_code, t.street_address_id
    HAVING count(DISTINCT z.postal_code) = 1
)
SELECT * FROM exact
UNION ALL SELECT * FROM prefix
UNION ALL SELECT * FROM sub
