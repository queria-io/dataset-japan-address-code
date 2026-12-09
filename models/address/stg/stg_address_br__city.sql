{# アドレス・ベース・レジストリの市区町村。管轄一覧表の名前と比較するため「ヶ」「ヵ」を「ケ」「カ」にした名前を持つ #}

select
    local_government_code,
    prefecture,
    county,
    city as city_and_county,
    ward,
    translate(city, 'ヶヵ', 'ケカ') as city_key,
    translate(coalesce(ward, ''), 'ヶヵ', 'ケカ') as ward_key,
    translate(coalesce(county, ''), 'ヶヵ', 'ケカ') as county_key,
    bool_or(ward is not null) over (partition by prefecture, city) as in_designated_city
from address_br.addresses.cities
where local_government_code is not null
