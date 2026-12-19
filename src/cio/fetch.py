"""Download the public sources and write filtered, checksummed snapshots.

``fetch_all`` writes data/raw/<snapshot>.csv and data/raw/manifest.json.
``live_check`` downloads again into memory and reports whether the
publisher's current release still reproduces the committed snapshot, so a
revised table is noticed instead of silently changing results.
"""

from __future__ import annotations

import csv
import hashlib
import io
import json
import ssl
import urllib.request
import zipfile
from datetime import UTC, datetime

import certifi

from .sources import RAW_DIR, SOURCES, WDS, Source

_TLS = ssl.create_default_context(cafile=certifi.where())
UA = "cio-open-data-pipeline/1.0 (+https://www150.statcan.gc.ca/t1/wds)"


def _get(url: str, data: bytes | None = None, timeout: int = 180) -> bytes:
    headers = {"User-Agent": UA}
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout, context=_TLS) as resp:  # noqa: S310 - fixed https hosts
        return resp.read()


def sha256(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def statcan_metadata(product_id: int) -> dict:
    body = json.dumps([{"productId": product_id}]).encode()
    obj = json.loads(_get(f"{WDS}/getCubeMetadata", data=body))[0]
    if obj.get("status") != "SUCCESS":
        raise RuntimeError(f"getCubeMetadata failed for {product_id}: {obj}")
    m = obj["object"]
    return {
        "release_time": m["releaseTime"],
        "cube_start": m["cubeStartDate"],
        "cube_end": m["cubeEndDate"],
        "title": m["cubeTitleEn"],
    }


def _download(src: Source) -> tuple[bytes, str, dict]:
    """Return (csv bytes, url, metadata)."""
    if src.kind == "statcan_wds":
        info = json.loads(_get(f"{WDS}/getFullTableDownloadCSV/{src.product_id}/en"))
        if info.get("status") != "SUCCESS":
            raise RuntimeError(f"getFullTableDownloadCSV failed: {info}")
        url = info["object"]
        archive = _get(url, timeout=600)
        meta = statcan_metadata(src.product_id)
        meta["archive_sha256"] = sha256(archive)
        with zipfile.ZipFile(io.BytesIO(archive)) as z:
            raw = z.read(f"{src.product_id}.csv")
        return raw, url, meta
    raw = _get(src.url, timeout=300)
    return raw, src.url, {"archive_sha256": sha256(raw)}


def filter_rows(src: Source, raw: bytes) -> tuple[bytes, int]:
    """Keep the rows in scope and re-serialize deterministically as UTF-8."""
    text = raw.decode(src.encoding)
    reader = csv.reader(io.StringIO(text))
    header = next(reader)
    idx = {c: header.index(c) for c in src.keep}
    out = io.StringIO()
    quoting = csv.QUOTE_ALL if src.kind == "statcan_wds" else csv.QUOTE_MINIMAL
    w = csv.writer(out, lineterminator="\n", quoting=quoting)
    w.writerow(header)
    n = 0
    for row in reader:
        if not row:
            continue
        if all(row[i] in allowed for (c, allowed), i in zip(src.keep.items(), idx.values(), strict=True)):
            w.writerow(row)
            n += 1
    return out.getvalue().encode("utf-8"), n


def fetch_one(src: Source) -> dict:
    raw, url, meta = _download(src)
    snap, n = filter_rows(src, raw)
    RAW_DIR.mkdir(parents=True, exist_ok=True)
    src.snapshot_path.write_bytes(snap)
    return {
        "title": src.title,
        "publisher": src.publisher,
        "licence": src.licence,
        "landing_page": src.landing_page,
        "download_url": url,
        "filter": {k: list(v) for k, v in src.keep.items()},
        "snapshot": f"data/raw/{src.snapshot}",
        "snapshot_rows": n,
        "snapshot_sha256": sha256(snap),
        "retrieved_utc": datetime.now(UTC).strftime("%Y-%m-%dT%H:%MZ"),
        **meta,
    }


def fetch_all(keys: list[str] | None = None) -> dict:
    manifest_path = RAW_DIR / "manifest.json"
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {}
    for key in keys or list(SOURCES):
        manifest[key] = fetch_one(SOURCES[key])
        print(f"{key}: {manifest[key]['snapshot_rows']} rows, sha256 {manifest[key]['snapshot_sha256'][:12]}")
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")
    return manifest


def verify_snapshots() -> list[str]:
    """Problems found comparing committed snapshots with the manifest (offline)."""
    manifest = json.loads((RAW_DIR / "manifest.json").read_text())
    problems = []
    for key, src in SOURCES.items():
        m = manifest.get(key)
        if m is None:
            problems.append(f"{key}: missing from manifest")
            continue
        b = src.snapshot_path.read_bytes()
        if sha256(b) != m["snapshot_sha256"]:
            problems.append(f"{key}: snapshot sha256 differs from manifest")
        rows = b.count(b"\n") - 1
        if rows != m["snapshot_rows"]:
            problems.append(f"{key}: {rows} rows, manifest says {m['snapshot_rows']}")
    return problems


def live_check() -> dict:
    """Re-download every source and compare it with the committed snapshot."""
    manifest = json.loads((RAW_DIR / "manifest.json").read_text())
    report = {"checked_utc": datetime.now(UTC).strftime("%Y-%m-%dT%H:%MZ"), "sources": {}}
    for key, src in SOURCES.items():
        try:
            raw, _, meta = _download(src)
            snap, n = filter_rows(src, raw)
            same = sha256(snap) == manifest[key]["snapshot_sha256"]
            report["sources"][key] = {
                "status": "unchanged" if same else "changed",
                "rows_live": n,
                "rows_snapshot": manifest[key]["snapshot_rows"],
                "release_time_live": meta.get("release_time"),
                "release_time_snapshot": manifest[key].get("release_time"),
            }
        except Exception as e:  # network or publisher outage: report, do not fail the pipeline
            report["sources"][key] = {"status": "unreachable", "error": f"{type(e).__name__}: {e}"}
    return report
