{# 不動産取引価格（reinfolib.real_estate.trade_prices）の地区。取引は位置を地区名（大字・町）までしか持たない。
   city_code は取引の city_code の値のまま（取引との結合の鍵。北海道などは先頭の 0 が落ちた 4 桁）。
   city_code_padded は 5 桁にそろえたもの #}

select distinct
    city_code,
    lpad(city_code, 5, '0') as city_code_padded,
    district_name,
    {{ oaza_name_normalize("district_name") }} as name
from reinfolib.real_estate.trade_prices
where coalesce(district_name, '') not in ('', '（大字なし）')
