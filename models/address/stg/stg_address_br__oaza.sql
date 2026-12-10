{# アドレス・ベース・レジストリの大字・町。廃止（confirmation_status_code = 3）の町字は除く #}

select
    left(local_government_code, 5) as city_code,
    local_government_code,
    street_address_id,
    {{ oaza_name_normalize("larger_section_town") }} as name,
    left(street_address_id, 4) as larger_section_town_id
from address_br.addresses.towns
where larger_section_town is not null
  and confirmation_status_code <> '3'
