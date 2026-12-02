#!/usr/bin/env python3
"""
node_data.db（実機のDB）を評価用の JSON に書き出す。tool/evaluate.dart の入力になる。

使い方:
    # 1) 実機（Android）から DB を取り出す（デバッグビルドのアプリのみ可）
    adb exec-out run-as com.example.astar_pathfinder cat databases/node_data.db > node_data.db

    # 2) JSON に変換（--photos を付けると写真も含め、記述子の比較評価ができる）
    python3 tool/export_eval_data.py node_data.db eval_data.json [--photos]

    # 3) 評価
    dart run tool/evaluate.dart eval_data.json [--recompute]

出力: 行の配列。各行は
    id, name, node_key, z, desc_version, vector(数値配列 or null),
    wifi({bssid: rssi}), photo(base64 or null, --photos 時のみ)
"""

import base64
import json
import sqlite3
import sys


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    with_photos = "--photos" in sys.argv
    if len(args) != 2:
        print(__doc__)
        sys.exit(1)
    db_path, out_path = args

    conn = sqlite3.connect(db_path)
    conn.row_factory = sqlite3.Row
    cols = {r[1] for r in conn.execute("PRAGMA table_info(embeddings)")}

    def col(name, default="NULL"):
        return name if name in cols else f"{default} AS {name}"

    query = (
        "SELECT id, name, vector, "
        f"{col('wifi')}, {col('z', '1')}, {col('node_key')}, "
        f"{col('desc_version', '1')}, {col('photo')} "
        "FROM embeddings ORDER BY id"
    )
    rows = []
    for r in conn.execute(query):
        vec = r["vector"]
        rows.append({
            "id": r["id"],
            "name": r["name"] or "",
            "node_key": r["node_key"],
            "z": r["z"] if r["z"] is not None else 1.0,
            "desc_version": r["desc_version"] or 1,
            "vector": [float(x) for x in vec.split(",")] if vec else None,
            "wifi": json.loads(r["wifi"]) if r["wifi"] else {},
            "photo": (base64.b64encode(r["photo"]).decode("ascii")
                      if with_photos and r["photo"] is not None else None),
        })
    conn.close()

    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(rows, f, ensure_ascii=False)
    n_photo = sum(1 for r in rows if r["photo"])
    n_wifi = sum(1 for r in rows if r["wifi"])
    n_key = sum(1 for r in rows if r["node_key"])
    print(f"{len(rows)} 行を書き出しました（ノード対応 {n_key} / WiFi {n_wifi} / 写真 {n_photo}）")


if __name__ == "__main__":
    main()
