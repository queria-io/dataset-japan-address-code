-- address_br.main.mart_town を読む。Queria の公開データセットの表をこのデータセットの raw とみなす
SELECT * RENAME (
    lg_code AS local_government_code,
    machiaza_id AS street_address_id,
    oaza_cho AS larger_section_town,
    koaza AS small_administrative_unit
) FROM address_br.main.mart_town
