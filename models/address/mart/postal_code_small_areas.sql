-- 郵便番号の範囲 (postal_code_areas) と国勢調査の小地域 (令和2年) の対応。1 行が郵便番号と小地域の 1 組。
-- 小地域の集計値を郵便番号へ面積で按分するための割合 (small_area_share) を持つ。
-- 持ち主の形 (postal_code_areas を参照) と小地域の重なりの面積を、持ち主に当たる郵便番号の数で等分する。
-- 範囲が重なる郵便番号に同じ人を二重に数えないため。町字の形どうしがわずかに重なり、小地域ごとの合計が
-- 1 を超えるときは、合計が 1 になるよう割る。郵便番号の当たらない所があると合計は 1 より小さい
WITH shape AS (
    SELECT local_government_code, street_address_id, geometry
    FROM {{ ref('town_shapes') }}
    WHERE shape_method <> 'parent_oaza'
),
town_zip AS (
    SELECT DISTINCT
        p.local_government_code,
        CASE WHEN s.street_address_id IS NOT NULL THEN p.street_address_id ELSE left(p.street_address_id, 4) || '000' END AS owner_id,
        p.postal_code
    FROM {{ ref('town_postal_codes') }} p
    LEFT JOIN shape s USING (local_government_code, street_address_id)
),
owner AS (
    SELECT local_government_code, owner_id, count(*) AS zip_count
    FROM town_zip
    GROUP BY local_government_code, owner_id
),
small_area AS (
    SELECT CAST(key_code AS VARCHAR) AS key_code, geometry, ST_Area(geometry) AS area
    FROM {{ ref('stg_e_stat__small_area') }}
    WHERE length(CAST(key_code AS VARCHAR)) IN (9, 11)
),
piece AS (
    SELECT
        s.local_government_code,
        s.street_address_id AS owner_id,
        a.key_code,
        ST_Area(ST_Intersection(s.geometry, a.geometry)) / a.area AS share
    FROM shape s
    JOIN owner o ON o.local_government_code = s.local_government_code AND o.owner_id = s.street_address_id
    JOIN small_area a ON ST_Intersects(s.geometry, a.geometry)
),
pair AS (
    SELECT z.postal_code, p.key_code, sum(p.share / o.zip_count) AS share
    FROM piece p
    JOIN owner o USING (local_government_code, owner_id)
    JOIN town_zip z USING (local_government_code, owner_id)
    WHERE p.share > 0
    GROUP BY z.postal_code, p.key_code
)
SELECT
    postal_code,
    key_code,
    share / greatest(1, sum(share) OVER (PARTITION BY key_code)) AS small_area_share
FROM pair
ORDER BY postal_code, key_code
