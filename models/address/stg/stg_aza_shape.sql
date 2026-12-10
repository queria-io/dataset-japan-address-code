-- raw_aza_shape の形 (WKB) を GEOMETRY にする
SELECT local_government_code, larger_section_town, chome, small_administrative_unit, parcels, ST_GeomFromWKB(geometry) AS geometry, moj_version
FROM {{ ref('raw_aza_shape') }}
