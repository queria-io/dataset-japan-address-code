{# 公共職業安定所（ハローワーク）の管轄一覧表の項目（mhlw.public_employment.jurisdiction_areas） #}

select prefecture_code, prefecture, office_name, office_kind, item_order, area_text
from mhlw.public_employment.jurisdiction_areas
