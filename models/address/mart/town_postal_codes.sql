-- 町字の郵便番号。ABR の町字マスタにも郵便番号の列はあるが、ほとんどの町字で空なので、
-- 日本郵便の郵便番号データの町域と町字を名前で突き合わせる。1 つの町字に郵便番号が
-- 複数当たることがある (町域が丁目や番地で分かれている所)。作り方は match_type:
--   abr     ABR の町字マスタの郵便番号
--   name    町域の名前が大字・町の名前と同じ
--   prefix  町域の名前が大字・町の名前の頭と同じ (ABR の「里白石字小野久保」に郵便番号の「里白石」)。最も長いもの
--   sub     町域が大字・町より細かく分かれていて (「南田中西原」「南田中北原」…)、それが全部同じ郵便番号
--   city    当たる町域が無いので、市区町村の「以下に掲載がない場合」の郵便番号。村全体で 1 つ (「山形村一円」) ならそれ
-- 名前の突き合わせは town_postal_code_matches。名前は「大字」と頭の「字」を外し、全角数字を漢数字に、異体字 (曾・峯・澤・瀧・驒 など) と「の」を片方にそろえる。
-- 町域の括弧書き (丁目・番地の範囲) は名前から外して比べる。ビルの階ごとの郵便番号は使わない
WITH town AS (
    SELECT DISTINCT local_government_code, street_address_id FROM {{ ref('stg_address_br__town') }}
),
-- 町字マスタの郵便番号は「6008049;6008050」のように ; で複数並ぶことがある
abr AS (
    SELECT DISTINCT local_government_code, street_address_id, replace(trim(unnest(string_split(postal_code, ';'))), '-', '') AS postal_code
    FROM {{ ref('stg_address_br__town') }}
    WHERE postal_code IS NOT NULL
),
city AS (
    SELECT local_government_code, coalesce(
        any_value(postal_code) FILTER (WHERE town = '以下に掲載がない場合'),
        CASE WHEN count(DISTINCT postal_code) = 1 THEN any_value(postal_code) END
    ) AS postal_code
    FROM {{ ref('stg_zipcode__zipcode') }}
    GROUP BY local_government_code
    HAVING postal_code IS NOT NULL
),
matched AS (
    SELECT local_government_code, street_address_id, postal_code, 'abr' AS match_type
    FROM abr
    UNION ALL
    SELECT m.*
    FROM {{ ref('town_postal_code_matches') }} m
    WHERE NOT EXISTS (SELECT 1 FROM abr a WHERE a.local_government_code = m.local_government_code AND a.street_address_id = m.street_address_id)
)
SELECT * FROM matched
UNION ALL
SELECT t.local_government_code, t.street_address_id, c.postal_code, 'city' AS match_type
FROM town t
JOIN city c USING (local_government_code)
WHERE NOT EXISTS (SELECT 1 FROM matched m WHERE m.local_government_code = t.local_government_code AND m.street_address_id = t.street_address_id)
ORDER BY local_government_code, street_address_id, postal_code
