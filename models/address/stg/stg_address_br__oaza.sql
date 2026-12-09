{# アドレス・ベース・レジストリの大字・町。廃止（status_flg = 3）の町字は除く #}

select
    left(lg_code, 5) as city_code,
    lg_code as local_government_code,
    machiaza_id as street_address_id,
    {{ oaza_name_normalize("oaza_cho") }} as name,
    left(machiaza_id, 4) as larger_section_town_id
from address_br.main.mart_town
where oaza_cho is not null
  and status_flg <> '3'
