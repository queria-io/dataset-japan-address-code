-- 郵便番号の範囲。公式の郵便番号の区域は無いので、町字と郵便番号の対応 (town_postal_codes) と
-- 町字の形 (town_shapes) から作る。1 行が郵便番号 1 つ。
-- 土地の 1 か所は 1 つの町字の形 (shape_method が parent_oaza でないもの) に入る。その形を「持ち主」にし、
-- 大字・町の形を借りた小字と形の無い町字は、同じ大字・町 (町字 ID の末尾 000) を持ち主にする。
-- 郵便番号の範囲は、その郵便番号の町字の持ち主の形を合わせたもの。
-- 1 つの持ち主に郵便番号が複数当たるとき (丁目や番地、小字で分かれる町域) は、どの郵便番号の範囲にも
-- 持ち主の形をまるごと入れ、範囲は重なる。shared_share はそのような形が範囲に占める割合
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
    SELECT z.local_government_code, z.owner_id, z.postal_code, s.geometry, count(*) OVER (PARTITION BY z.local_government_code, z.owner_id) AS zip_count
    FROM town_zip z
    JOIN shape s ON s.local_government_code = z.local_government_code AND s.street_address_id = z.owner_id
)
SELECT
    postal_code,
    -- 郵便番号は市区町村をまたがない (またぐものは最初の市区町村)
    min(local_government_code) AS local_government_code,
    count(*) AS town_count,
    ST_CollectionExtract(ST_MakeValid(ST_Union_Agg(geometry)), 3) AS geometry,
    coalesce(sum(ST_Area(geometry)) FILTER (WHERE zip_count > 1), 0) / sum(ST_Area(geometry)) AS shared_share
FROM owner
GROUP BY postal_code
ORDER BY postal_code
