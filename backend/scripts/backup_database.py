#!/usr/bin/env python3
"""Read-only backup of every table to JSON Lines files.

    python scripts/backup_database.py --out C:/path/outside/the/repo

Connects to DATABASE_URL (or the URL in --url-file), opens a single read-only
transaction so all tables come from one consistent snapshot, and writes:

    <out>/<timestamp>/<table>.jsonl    one JSON object per row
    <out>/<timestamp>/manifest.json    tables, row counts, column names

Nothing in the database is changed. The files contain emails and password
hashes: keep them out of git and delete them when no longer needed.
"""
import argparse
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path

from sqlalchemy import MetaData, create_engine, select, text


def database_url(url_file):
    if url_file:
        url = Path(url_file).read_text(encoding="utf-8").strip()
    else:
        url = os.environ.get("DATABASE_URL", "").strip()
    if not url:
        sys.exit("No database URL: set DATABASE_URL or pass --url-file.")
    if url.startswith("postgres://"):
        url = "postgresql://" + url[len("postgres://"):]
    return url


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", required=True, help="folder to write the backup into (outside the repo)")
    parser.add_argument("--url-file", help="file holding the database URL, instead of DATABASE_URL")
    args = parser.parse_args()

    repo = Path(__file__).resolve().parents[2]
    out_root = Path(args.out).resolve()
    if repo == out_root or repo in out_root.parents:
        sys.exit("Refusing to write a backup inside the repository.")

    engine = create_engine(database_url(args.url_file))
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    target = out_root / stamp
    target.mkdir(parents=True, exist_ok=False)

    manifest = {"created_at": stamp, "dialect": engine.dialect.name, "tables": {}}
    with engine.connect() as conn:
        if engine.dialect.name == "postgresql":
            conn.execute(text("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY"))
        meta = MetaData()
        meta.reflect(bind=conn)
        for table in meta.sorted_tables:
            rows = 0
            with open(target / f"{table.name}.jsonl", "w", encoding="utf-8") as fh:
                for row in conn.execute(select(table)).mappings():
                    fh.write(json.dumps(dict(row), default=str, ensure_ascii=False) + "\n")
                    rows += 1
            manifest["tables"][table.name] = {"rows": rows, "columns": [c.name for c in table.columns]}
            print(f"{table.name}: {rows} rows")
        conn.rollback()

    (target / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"Backup written to {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
