-- 町字の形。公式の町字ポリゴンは無いので、国勢調査の小地域 (令和2年) の形から作る。
-- 小地域ごとに、そこへ当たる町字を「持ち主」にする:
--   持ち主が 1 つ  小地域の形をそのまま持ち主に渡す
--   持ち主が複数   代表点 (住居表示の町字は小地域の中の街区の代表点) のボロノイ図で小地域を切り分ける
-- 持ち主は小字でない町字と、名前で当たった小字。点だけで当たった小字は、その小地域に
-- ほかの持ち主がいないときに限り、同じ大字・町 (町字 ID の末尾 000) を持ち主にする。
-- 法務省の地図の筆を大字・丁目・小字ごとに合わせた形 (section_shapes) が当たる町字は、筆で覆えた所を筆の形にし、
-- 覆えない所 (形の無い筆や登記の無い道路など) だけ小地域から作った形を残す。
-- 形の無い小字には、同じ大字・町の形を渡す。作り方は shape_method:
--   parcel      筆の形 (覆えない所は小地域から作った形)。筆の分は parcel_share
--   small_area  小地域の形をそのまま (複数なら合わせた形)
--   voronoi     少なくとも 1 つの小地域を点で切り分けた
--   parent_oaza 小字。同じ大字・町の形
WITH town AS (
    SELECT
        local_government_code,
        street_address_id,
        bool_or(small_administrative_unit IS NOT NULL) AS is_small_administrative_unit,
        bool_or(displayed_address_flag = '1') AS is_rsdt,
        any_value(geometry) FILTER (WHERE geometry IS NOT NULL) AS point
    FROM {{ ref('stg_address_br__town') }}
    GROUP BY local_government_code, street_address_id
),
small_area AS (
    SELECT CAST(key_code AS VARCHAR) AS key_code, geometry
    FROM {{ ref('stg_e_stat__small_area') }}
),
pair AS (
    SELECT p.local_government_code, p.street_address_id, p.key_code, t.is_small_administrative_unit AND p.method = 'point' AS folds
    FROM {{ ref('town_small_areas') }} p
    JOIN town t USING (local_government_code, street_address_id)
    WHERE p.key_code IS NOT NULL
),
-- 持ち主 (owner_*) と、その点を出す町字 (local_government_code, street_address_id)
member AS (
    SELECT local_government_code AS owner_lg, street_address_id AS owner_id, key_code, local_government_code, street_address_id
    FROM pair
    WHERE NOT folds
    UNION ALL
    SELECT p.local_government_code, left(p.street_address_id, 4) || '000', p.key_code, p.local_government_code, p.street_address_id
    FROM pair p
    JOIN town o ON o.local_government_code = p.local_government_code AND o.street_address_id = left(p.street_address_id, 4) || '000' AND NOT o.is_small_administrative_unit
    WHERE p.folds AND NOT EXISTS (SELECT 1 FROM pair x WHERE x.key_code = p.key_code AND NOT x.folds)
),
owners AS (
    SELECT key_code, count(DISTINCT (owner_lg, owner_id)) AS n
    FROM member
    GROUP BY key_code
),
whole AS (
    SELECT DISTINCT m.owner_lg, m.owner_id, s.geometry, false AS split
    FROM member m
    JOIN owners o USING (key_code)
    JOIN small_area s USING (key_code)
    WHERE o.n = 1
),
shared AS (
    SELECT m.*, s.geometry AS area
    FROM member m
    JOIN owners o USING (key_code)
    JOIN small_area s USING (key_code)
    WHERE o.n > 1
),
block_point AS (
    SELECT m.owner_lg, m.owner_id, m.key_code, b.geometry AS point
    FROM shared m
    JOIN town t USING (local_government_code, street_address_id)
    JOIN {{ ref('stg_address_br__rsdtdsp_blk') }} b USING (local_government_code, street_address_id)
    WHERE t.is_rsdt AND b.geometry IS NOT NULL AND ST_Contains(m.area, b.geometry)
),
-- 小地域の中に街区の点が無い町字は、町字の代表点を使う
generator AS (
    SELECT *
    FROM (
        SELECT * FROM block_point
        UNION ALL
        SELECT m.owner_lg, m.owner_id, m.key_code, t.point
        FROM shared m
        JOIN town t USING (local_government_code, street_address_id)
        WHERE t.point IS NOT NULL
            AND NOT EXISTS (
                SELECT 1 FROM block_point b
                WHERE b.key_code = m.key_code AND b.owner_lg = m.owner_lg AND b.owner_id = m.owner_id
            )
    )
    -- 同じ位置の点が持ち主をまたぐと、切り分けた形が重なる。1 つだけ残す
    QUALIFY row_number() OVER (PARTITION BY key_code, ST_AsWKB(point) ORDER BY owner_lg, owner_id) = 1
),
-- ボロノイ図の外周は点の範囲で決まるので、遠い点を 4 つ足して小地域を覆う。
-- 町字の代表点は小地域の外にもあるので、小地域と点を合わせた外接矩形 (一辺 d 以下) から 3d 離す。
-- 矩形の中ではどの点からも √2·d 以内、足した点からは 3√2·d 以上なので、足した点は小地域の中を取らない
frame AS (
    SELECT key_code, area, points, x0 - 3 * d AS x0, y0 - 3 * d AS y0, x1 + 3 * d AS x1, y1 + 3 * d AS y1
    FROM (
        SELECT *, greatest(x1 - x0, y1 - y0) AS d
        FROM (
            SELECT
                g.key_code,
                s.geometry AS area,
                g.points,
                least(ST_XMin(s.geometry), g.px0) AS x0,
                least(ST_YMin(s.geometry), g.py0) AS y0,
                greatest(ST_XMax(s.geometry), g.px1) AS x1,
                greatest(ST_YMax(s.geometry), g.py1) AS y1
            FROM (
                SELECT
                    key_code,
                    list(point) AS points,
                    min(ST_X(point)) AS px0,
                    min(ST_Y(point)) AS py0,
                    max(ST_X(point)) AS px1,
                    max(ST_Y(point)) AS py1
                FROM generator
                GROUP BY key_code
            ) g
            JOIN small_area s USING (key_code)
        )
    )
),
diagram AS (
    SELECT key_code, area, unnest(ST_Dump(ST_VoronoiDiagram(ST_Collect(
        points || [ST_Point(x0, y0), ST_Point(x1, y0), ST_Point(x0, y1), ST_Point(x1, y1)]
    ))), recursive := true)
    FROM frame
),
cut AS (
    SELECT g.owner_lg, g.owner_id, ST_Intersection(d.geom, d.area) AS geometry, true AS split
    FROM diagram d
    JOIN generator g ON g.key_code = d.key_code AND ST_Contains(d.geom, g.point)
),
own AS (
    SELECT
        owner_lg AS local_government_code,
        owner_id AS street_address_id,
        -- 合わせた形が不正 (自己交差など) になる行があるので直し、面だけを残す
        ST_CollectionExtract(ST_MakeValid(ST_Union_Agg(geometry)), 3) AS geometry,
        CASE WHEN bool_or(split) THEN 'voronoi' ELSE 'small_area' END AS shape_method
    FROM (SELECT * FROM whole UNION ALL SELECT * FROM cut)
    WHERE NOT ST_IsEmpty(geometry)
    GROUP BY owner_lg, owner_id
),
-- 法務省の地図の字を町字に当てる。大字・丁目・小字の名前がそろう町字に当て、無ければ同じ大字・丁目で
-- 小字の無い町字に当てる。当てる先が 2 つ以上ある字は使わない。丁目は数字だけで比べる
town_name AS (
    SELECT DISTINCT local_government_code, street_address_id, larger_section_town, coalesce(chome_number, '') AS chome, coalesce(small_administrative_unit, '') AS small_administrative_unit
    FROM {{ ref('stg_address_br__town') }}
),
aza AS (
    SELECT
        local_government_code,
        regexp_replace(larger_section_town, '^大字', '') AS larger_section_town,
        coalesce(regexp_replace(translate(chome, '０１２３４５６７８９', '0123456789'), '[^0-9]', '', 'g'), '') AS chome,
        coalesce(small_administrative_unit, '') AS small_administrative_unit,
        geometry
    FROM {{ ref('section_shapes') }}
),
exact AS (
    SELECT local_government_code, larger_section_town, chome, small_administrative_unit, count(*) AS n, any_value(street_address_id) AS street_address_id
    FROM town_name
    GROUP BY ALL
),
fold AS (
    SELECT local_government_code, larger_section_town, chome, count(*) AS n, any_value(street_address_id) AS street_address_id
    FROM town_name
    WHERE small_administrative_unit = ''
    GROUP BY ALL
),
parcel AS (
    SELECT local_government_code, street_address_id, ST_CollectionExtract(ST_MakeValid(ST_Union_Agg(geometry)), 3) AS geometry
    FROM (
        SELECT
            a.local_government_code,
            CASE WHEN e.n = 1 THEN e.street_address_id WHEN e.n IS NULL AND f.n = 1 THEN f.street_address_id END AS street_address_id,
            a.geometry
        FROM aza a
        LEFT JOIN exact e USING (local_government_code, larger_section_town, chome, small_administrative_unit)
        LEFT JOIN fold f USING (local_government_code, larger_section_town, chome)
    )
    WHERE street_address_id IS NOT NULL
    GROUP BY local_government_code, street_address_id
),
-- 小地域から作った形のうち、どの町字かの筆で覆えた所。市区町村をまたいで重ねる
covered AS (
    SELECT o.local_government_code, o.street_address_id, ST_Union_Agg(p.geometry) AS geometry
    FROM own o
    JOIN parcel p ON ST_Intersects(o.geometry, p.geometry)
    GROUP BY o.local_government_code, o.street_address_id
),
merged AS (
    SELECT
        local_government_code,
        street_address_id,
        ST_CollectionExtract(ST_MakeValid(ST_Union(
            coalesce(p.geometry, ST_GeomFromText('POLYGON EMPTY')),
            CASE
                WHEN o.geometry IS NULL THEN ST_GeomFromText('POLYGON EMPTY')
                WHEN c.geometry IS NULL THEN o.geometry
                ELSE ST_Difference(o.geometry, c.geometry)
            END
        )), 3) AS geometry,
        CASE WHEN p.geometry IS NULL THEN o.shape_method ELSE 'parcel' END AS shape_method,
        ST_Area(p.geometry) AS parcel_area
    FROM own o
    FULL JOIN parcel p USING (local_government_code, street_address_id)
    LEFT JOIN covered c USING (local_government_code, street_address_id)
),
shaped AS (
    SELECT local_government_code, street_address_id, geometry, shape_method, least(coalesce(parcel_area, 0) / ST_Area(geometry), 1) AS parcel_share
    FROM merged
    WHERE NOT ST_IsEmpty(geometry)
),
parent_shape AS (
    SELECT t.local_government_code, t.street_address_id, o.geometry, 'parent_oaza' AS shape_method, NULL::DOUBLE AS parcel_share
    FROM town t
    JOIN shaped o ON o.local_government_code = t.local_government_code AND o.street_address_id = left(t.street_address_id, 4) || '000'
    WHERE t.is_small_administrative_unit
        AND NOT EXISTS (SELECT 1 FROM shaped x WHERE x.local_government_code = t.local_government_code AND x.street_address_id = t.street_address_id)
)
SELECT * FROM shaped
UNION ALL
SELECT * FROM parent_shape
ORDER BY local_government_code, street_address_id
