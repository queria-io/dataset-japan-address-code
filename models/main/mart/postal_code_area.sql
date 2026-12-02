-- 郵便番号の範囲。公式の郵便番号の区域は無いので、町字と郵便番号の対応 (town_postal_code) と
-- 町字の形 (town_shape) から作る。1 行が郵便番号 1 つ。
-- 土地の 1 か所は 1 つの町字の形 (shape_method が parent_oaza でないもの) に入る。その形を「持ち主」にし、
-- 大字・町の形を借りた小字と形の無い町字は、同じ大字・町 (町字 ID の末尾 000) を持ち主にする。
-- 郵便番号の範囲は、その郵便番号の町字の持ち主の形を合わせたもの。
-- 1 つの持ち主に郵便番号が複数当たるとき (丁目や番地、小字で分かれる町域) は、どの郵便番号の範囲にも
-- 持ち主の形をまるごと入れ、範囲は重なる。shared_share はそのような形が範囲に占める割合
WITH shape AS (
    SELECT lg_code, machiaza_id, geometry
    FROM {{ ref('town_shape') }}
    WHERE shape_method <> 'parent_oaza'
),
town_zip AS (
    SELECT DISTINCT
        p.lg_code,
        CASE WHEN s.machiaza_id IS NOT NULL THEN p.machiaza_id ELSE left(p.machiaza_id, 4) || '000' END AS owner_id,
        p.zipcode
    FROM {{ ref('town_postal_code') }} p
    LEFT JOIN shape s USING (lg_code, machiaza_id)
),
owner AS (
    SELECT z.lg_code, z.owner_id, z.zipcode, s.geometry, count(*) OVER (PARTITION BY z.lg_code, z.owner_id) AS zip_count
    FROM town_zip z
    JOIN shape s ON s.lg_code = z.lg_code AND s.machiaza_id = z.owner_id
)
SELECT
    zipcode,
    -- 郵便番号は市区町村をまたがない (またぐものは最初の市区町村)
    min(lg_code) AS lg_code,
    count(*) AS town_count,
    ST_CollectionExtract(ST_MakeValid(ST_Union_Agg(geometry)), 3) AS geometry,
    coalesce(sum(ST_Area(geometry)) FILTER (WHERE zip_count > 1), 0) / sum(ST_Area(geometry)) AS shared_share
FROM owner
GROUP BY zipcode
ORDER BY zipcode
