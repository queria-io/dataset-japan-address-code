{# 不動産取引価格（reinfolib.main.mart_trade_prices）の地区と国勢調査の小地域の対応。
   地区名をアドレス・ベース・レジストリの大字・町の名前に当て、その町字を town_small_areas で小地域に結合する。
   取引には (municipality_code, district_name) と (city_code, district_name) で結合する #}

with district as (
    select * from {{ ref('stg_reinfolib__trade_districts') }}
),

larger_section_town as (
    select * from {{ ref('stg_address_br__oaza') }}
),

matched as (
    select d.city_code, d.district_name, o.local_government_code, o.larger_section_town_id, o.street_address_id
    from district d
    join larger_section_town o on o.city_code = d.city_code_padded and o.name = d.name
    -- 正規化すると空になる地区名（「一丁目」だけなど）は当てない
    where d.name <> ''
),

-- 同じ市区町村に同じ名前の大字・町が複数あるときは larger_section_town_count に数を出す
larger_section_town_count as (
    select city_code, district_name, count(distinct larger_section_town_id) as larger_section_town_count
    from matched
    group by all
),

small_area as (
    select distinct m.city_code, m.district_name, m.local_government_code, s.key_code
    from matched m
    join {{ ref('town_small_areas') }} s using (local_government_code, street_address_id)
    where s.key_code is not null
)

select
    d.city_code,
    d.district_name,
    s.local_government_code,
    s.key_code,
    left(s.key_code, 9) as town_code,
    coalesce(c.larger_section_town_count, 0) as larger_section_town_count
from district d
left join small_area s using (city_code, district_name)
left join larger_section_town_count c using (city_code, district_name)
order by d.city_code, d.district_name, s.key_code
