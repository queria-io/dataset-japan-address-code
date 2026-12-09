{# アドレス・ベース・レジストリの市区町村。管轄一覧表の名前と比較するため「ヶ」「ヵ」を「ケ」「カ」にした名前を持つ。
   address_br の列名（lg_code・pref_name など）は読む先の公開名のまま。ここで新しい名前にする #}

select
    lg_code as local_government_code,
    pref_name as prefecture,
    county_name as county,
    city_name as city_and_county,
    ward_name as ward,
    translate(city_name, 'ヶヵ', 'ケカ') as city_key,
    translate(coalesce(ward_name, ''), 'ヶヵ', 'ケカ') as ward_key,
    translate(coalesce(county_name, ''), 'ヶヵ', 'ケカ') as county_key,
    bool_or(ward_name is not null) over (partition by pref_name, city_name) as in_designated_city
from address_br.main.mart_city
where lg_code is not null
