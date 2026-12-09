{# 市区町村の町・字（大字・町）の名前。管轄一覧表の「Xのうち」の後ろの項目が町・字かどうかを見る #}

select distinct local_government_code, translate(larger_section_town, 'ヶヵ', 'ケカ') as name
from address_br.addresses.towns
where larger_section_town is not null
