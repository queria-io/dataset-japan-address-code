-- zipcode.main.mart_zipcode を読む。Queria の公開データセットの表をこのデータセットの raw とみなす
SELECT * RENAME (lg_code AS local_government_code, zipcode AS postal_code) FROM zipcode.main.mart_zipcode
