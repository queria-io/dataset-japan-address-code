"""法務省の地図の筆の形を、大字・丁目・小字ごとに合わせて Parquet にする。

筆は全国 2.45 億あり、dbt の 1 つの集約で合わせるとメモリに乗らないので、公開済みの
geospatial.cadastral_maps.parcels を市区町村ごとに読んで合わせる。形の無い筆（任意座標系）と、図面の外の
土地を指す筆（地番に「地区外」「別図」）は使わない。コードは登記所ごとに振られていることが
あるので、名前の組でまとめる。

全国を合わせるには数時間かかる。法務省の地図は年 1 回しか変わらないので、前回公開した
address.section_shapes が今の cadastral_maps と同じデータから作ったものなら、それを使い回す。
geospatial はほかのスキーマ（links など）の更新でもバージョンが進むので、cadastral_maps のテーブルの
データファイルの組で見る。

出力: data/aza/*.parquet（models/address/raw/raw_aza_shape.sql が読む。列は公開名）
"""

import logging
import os
from multiprocessing import Pool
from pathlib import Path

import duckdb

logger = logging.getLogger("pipelines")

AZA_DIR = Path("data/aza")
GEOSPATIAL = "ducklake:https://data.queria.io/datasets/queria/geospatial/metadata.db"
PREVIOUS = "ducklake:https://data.queria.io/datasets/queria/japan_address_code/metadata.db"

SQL = """
COPY (
    SELECT
        local_government_code,
        larger_section_town,
        chome,
        small_administrative_unit,
        count(*) AS parcels,
        ST_AsWKB(ST_CollectionExtract(ST_MakeValid(ST_Union_Agg(geometry)), 3)) AS geometry,
        '{moj_version}' AS moj_version
    FROM geospatial.cadastral_maps.parcels
    WHERE local_government_code = '{lg_code}'
        AND geometry IS NOT NULL
        AND larger_section_town IS NOT NULL
        AND land_number NOT LIKE '%地区外%'
        AND land_number NOT LIKE '%別図%'
    GROUP BY ALL
    ORDER BY ALL
) TO '{output}' (FORMAT parquet, COMPRESSION zstd)
"""

con: duckdb.DuckDBPyConnection | None = None
moj_version = ""


def connect() -> duckdb.DuckDBPyConnection:
    c = duckdb.connect(config={"custom_user_agent": os.environ.get("QUERIA_USER_AGENT", "")})
    c.execute("INSTALL spatial; LOAD spatial; INSTALL ducklake; INSTALL httpfs; SET threads = 1; SET enable_progress_bar = false")
    c.execute(f"ATTACH '{GEOSPATIAL}' AS geospatial (READ_ONLY)")
    return c


def init_worker(version: str) -> None:
    global con, moj_version
    con = connect()
    moj_version = version


def union_city(lg_code: str) -> str:
    assert lg_code.isdigit(), lg_code
    output = AZA_DIR / f"{lg_code}.parquet"
    if output.exists():
        return lg_code
    partial = output.with_name(output.name + ".part")
    con.execute(SQL.format(lg_code=lg_code, moj_version=moj_version, output=partial))
    # 形のある筆が 1 つも無い市区町村は、DuckDB がファイルを作らない
    if partial.exists():
        partial.replace(output)
    return lg_code


# cadastral_maps の今のデータの目印。データファイルの名前は書くたびに新しくなるので、
# 今のデータファイルの組が同じなら同じデータを指す
CHIZU_VERSION = """
SELECT 'chizu:' || md5(string_agg(f.path, ',' ORDER BY f.path))
FROM __ducklake_metadata_geospatial.ducklake_data_file AS f
JOIN __ducklake_metadata_geospatial.ducklake_table AS t USING (table_id)
JOIN __ducklake_metadata_geospatial.ducklake_schema AS s USING (schema_id)
WHERE s.schema_name = 'cadastral_maps'
    AND s.end_snapshot IS NULL AND t.end_snapshot IS NULL AND f.end_snapshot IS NULL
"""


def current_version(c: duckdb.DuckDBPyConnection) -> str:
    """geospatial.cadastral_maps の今のデータの目印。"""
    return c.execute(CHIZU_VERSION).fetchone()[0]


# 旧名（main.aza_shape）で公開した前回の形。改名の後の初回だけ読む
OLD_SHAPES = """
SELECT lg_code AS local_government_code, oaza AS larger_section_town, chome,
    koaza AS small_administrative_unit, parcels, ST_AsWKB(geometry) AS geometry, '{version}' AS moj_version
FROM previous.main.aza_shape
"""

# 市区町村ごとの、合わせる対象の筆の数。形の有無は latitude で見て、重い geometry を読まない
PARCEL_COUNTS = """
SELECT local_government_code, count(*)
FROM geospatial.cadastral_maps.parcels
WHERE latitude IS NOT NULL
    AND larger_section_town IS NOT NULL
    AND land_number NOT LIKE '%地区外%'
    AND land_number NOT LIKE '%別図%'
GROUP BY ALL
ORDER BY ALL
"""

OLD_PARCEL_COUNTS = "SELECT lg_code, sum(parcels) FROM previous.main.aza_shape GROUP BY ALL ORDER BY ALL"


def write_previous(c: duckdb.DuckDBPyConnection, select: str) -> None:
    for old in AZA_DIR.glob("*.parquet*"):
        old.unlink()
    c.execute(f"COPY ({select}) TO '{AZA_DIR / 'previous.parquet'}' (FORMAT parquet, COMPRESSION zstd)")


def reuse_old_name(c: duckdb.DuckDBPyConnection, version: str) -> bool:
    """旧名の前回の形を、市区町村ごとの筆の数が今の cadastral_maps と同じなら使い回す。"""
    try:
        old_counts = c.execute(OLD_PARCEL_COUNTS).fetchall()
    except duckdb.Error as e:
        logger.info("  旧名の前回の形も読めない: %s", e)
        return False
    if old_counts != c.execute(PARCEL_COUNTS).fetchall():
        logger.info("  旧名の前回の形は筆の数が今と違う")
        return False
    write_previous(c, OLD_SHAPES.format(version=version))
    return True


def reuse_previous(c: duckdb.DuckDBPyConnection, version: str) -> bool:
    """前回の section_shapes が同じ cadastral_maps から作ったものなら data/aza に書き出す。"""
    try:
        c.execute(f"ATTACH '{PREVIOUS}' AS previous (READ_ONLY)")
        versions = c.execute("SELECT DISTINCT moj_version FROM previous.address.section_shapes").fetchall()
    except duckdb.Error as e:
        logger.info("  前回の section_shapes を読めない: %s", e)
        return reuse_old_name(c, version)
    if versions != [(version,)]:
        logger.info("  前回の section_shapes は別の cadastral_maps から作ったもの: %s", versions)
        return False
    write_previous(
        c,
        "SELECT local_government_code, larger_section_town, chome, small_administrative_unit, parcels, "
        "ST_AsWKB(geometry) AS geometry, moj_version FROM previous.address.section_shapes",
    )
    return True


def union_all() -> None:
    """途中で止まったら、同じ cadastral_maps のデータで済んだ市区町村は合わせ直さない。"""
    AZA_DIR.mkdir(parents=True, exist_ok=True)
    marker = AZA_DIR / "moj_version"
    with connect() as c:
        version = current_version(c)
        logger.info("  cadastral_maps のデータ %s", version)
        if not marker.exists() or marker.read_text() != version:
            for old in AZA_DIR.glob("*.parquet*"):
                old.unlink()
            marker.write_text(version)
        if reuse_previous(c, version):
            logger.info("  前回の section_shapes を使い回す")
            return
        cities = [r[0] for r in c.execute("SELECT DISTINCT local_government_code FROM geospatial.cadastral_maps.source_files ORDER BY 1").fetchall()]
    logger.info("  %d 市区町村を合わせる", len(cities))
    for part in AZA_DIR.glob("*.part"):
        part.unlink()
    with Pool(initializer=init_worker, initargs=(version,)) as pool:
        for done, city in enumerate(pool.imap_unordered(union_city, cities), 1):
            if done % 100 == 0 or done == len(cities):
                logger.info("  [%d/%d] %s", done, len(cities), city)
