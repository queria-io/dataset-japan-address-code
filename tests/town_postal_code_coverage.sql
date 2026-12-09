-- 郵便番号の無い町字と、市区町村全体の郵便番号 (city) に落ちる町字が 5% を超えたら落とす
WITH town AS (
    SELECT DISTINCT local_government_code, street_address_id FROM {{ ref('stg_address_br__town') }}
),
p AS (
    SELECT local_government_code, street_address_id, bool_and(match_type = 'city') AS city
    FROM {{ ref('town_postal_codes') }}
    GROUP BY local_government_code, street_address_id
)
SELECT count(*) FILTER (WHERE p.local_government_code IS NULL) AS missing,
    count(*) FILTER (WHERE p.city) / count(*) AS city_share
FROM town t
LEFT JOIN p USING (local_government_code, street_address_id)
HAVING missing > 0 OR city_share > 0.05
