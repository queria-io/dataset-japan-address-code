{# 不動産取引価格（reinfolib.real_estate.trade_prices）の地区。取引は位置を地区名（大字・町）までしか持たない。
   city_code は 5 桁の市区町村コード（取引との結合の鍵）。取引の city_code が先頭の 0 の落ちた 4 桁でも 5 桁にそろえる。
   city_code_padded は city_code と同じ値 #}

select distinct
    lpad(city_code, 5, '0') as city_code,
    lpad(city_code, 5, '0') as city_code_padded,
    district_name,
    {{ oaza_name_normalize("district_name") }} as name
from reinfolib.real_estate.trade_prices
where coalesce(district_name, '') not in ('', '（大字なし）')
