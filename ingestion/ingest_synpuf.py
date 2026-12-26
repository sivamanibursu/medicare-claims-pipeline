"""
Week 1: ingest CMS DE-SynPUF files into S3 as Parquet (bronze / raw layer).

Steps for each file:
  1. Download the zip from CMS (skipped if already downloaded)
  2. Extract the CSV
  3. Convert CSV -> Parquet with Polars (all columns kept as strings, so the
     raw layer is an exact copy; types are cast later in dbt)
  4. Upload to s3://<bucket>/raw/<file_type>/sample_<n>/<file>.parquet
  5. Write a manifest (row counts per file) for raw -> bronze reconciliation

Setup:
  pip install polars requests boto3
  aws configure            # or set AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY

Run:
  python ingest_synpuf.py --bucket my-claims-bucket --sample 1
  python ingest_synpuf.py --bucket my-claims-bucket --sample 1 --skip-upload   # local only
"""

import argparse
import json
import logging
import zipfile
from datetime import datetime, timezone
from pathlib import Path

import boto3
import polars as pl
import requests

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("ingest")

CMS = "https://www.cms.gov/research-statistics-data-and-systems/downloadable-public-use-files/synpufs/downloads"
CMS_FILES = "https://downloads.cms.gov/files"
CMS_2010_S1 = "https://www.cms.gov/research-statistics-data-and-systems/statistics-trends-and-reports/synpufs/downloads/de1_0_2010_beneficiary_summary_file_sample_20.zip"


def file_list(sample: int) -> list[dict]:
    """URLs for one sample. Patterns taken from the CMS Sample 1 download page."""
    s = sample
    return [
        {"type": "beneficiary", "year": "2008", "url": f"{CMS}/de1_0_2008_beneficiary_summary_file_sample_{s}.zip"},
        {"type": "beneficiary", "year": "2009", "url": f"{CMS}/de1_0_2009_beneficiary_summary_file_sample_{s}.zip"},
        # CMS mislabels the 2010 file for sample 1: its link says sample_20 and sits in
        # another folder, but the zip holds DE1_0_2010_Beneficiary_Summary_File_Sample_1.csv
        {"type": "beneficiary", "year": "2010", "url": CMS_2010_S1 if s == 1 else f"{CMS}/de1_0_2010_beneficiary_summary_file_sample_{s}.zip"},
        {"type": "inpatient", "year": "2008_2010", "url": f"{CMS}/de1_0_2008_to_2010_inpatient_claims_sample_{s}.zip"},
        {"type": "outpatient", "year": "2008_2010", "url": f"{CMS}/de1_0_2008_to_2010_outpatient_claims_sample_{s}.zip"},
        {"type": "carrier", "year": "2008_2010_a", "url": f"{CMS_FILES}/DE1_0_2008_to_2010_Carrier_Claims_Sample_{s}A.zip"},
        {"type": "carrier", "year": "2008_2010_b", "url": f"{CMS_FILES}/DE1_0_2008_to_2010_Carrier_Claims_Sample_{s}B.zip"},
        {"type": "rx", "year": "2008_2010", "url": f"{CMS_FILES}/DE1_0_2008_to_2010_Prescription_Drug_Events_Sample_{s}.zip"},
    ]


def download(url: str, dest: Path) -> Path:
    if dest.exists() and dest.stat().st_size > 0:
        log.info("Already downloaded: %s", dest.name)
        return dest
    log.info("Downloading %s", url)
    with requests.get(url, stream=True, timeout=120) as r:
        r.raise_for_status()
        tmp = dest.with_suffix(".part")
        with open(tmp, "wb") as f:
            for chunk in r.iter_content(chunk_size=1 << 20):
                f.write(chunk)
        tmp.rename(dest)
    return dest


def extract_csv(zip_path: Path, out_dir: Path) -> Path:
    with zipfile.ZipFile(zip_path) as z:
        csvs = [n for n in z.namelist() if n.lower().endswith(".csv")]
        if len(csvs) != 1:
            raise ValueError(f"{zip_path.name}: expected 1 CSV, found {csvs}")
        z.extract(csvs[0], out_dir)
        return out_dir / csvs[0]


def csv_to_parquet(csv_path: Path, parquet_path: Path) -> int:
    # infer_schema=False keeps every column as a string: raw layer = exact copy
    df = pl.read_csv(csv_path, infer_schema=False)
    df = df.with_columns(pl.lit(csv_path.name).alias("_source_file"))
    df.write_parquet(parquet_path, compression="zstd")
    log.info("Wrote %s (%d rows, %d cols)", parquet_path.name, df.height, df.width)
    return df.height


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--bucket", required=True)
    p.add_argument("--sample", type=int, default=1, choices=range(1, 21))
    p.add_argument("--workdir", default="data")
    p.add_argument("--skip-upload", action="store_true")
    args = p.parse_args()

    work = Path(args.workdir) / f"sample_{args.sample}"
    zips, csvs, parquet = work / "zip", work / "csv", work / "parquet"
    for d in (zips, csvs, parquet):
        d.mkdir(parents=True, exist_ok=True)

    s3 = None if args.skip_upload else boto3.client("s3")
    manifest = {"sample": args.sample, "run_at": datetime.now(timezone.utc).isoformat(), "files": []}

    for f in file_list(args.sample):
        name = f"{f['type']}_{f['year']}_sample_{args.sample}"
        try:
            z = download(f["url"], zips / f"{name}.zip")
            c = extract_csv(z, csvs)
            pq = parquet / f"{name}.parquet"
            rows = csv_to_parquet(c, pq)
            key = f"raw/{f['type']}/sample_{args.sample}/{pq.name}"
            if s3:
                s3.upload_file(str(pq), args.bucket, key)
                log.info("Uploaded s3://%s/%s", args.bucket, key)
            manifest["files"].append({"file": pq.name, "s3_key": key, "rows": rows, "status": "ok"})
        except Exception as e:  # keep going, record the failure
            log.error("Failed %s: %s", name, e)
            manifest["files"].append({"file": name, "status": "failed", "error": str(e)})

    m_path = work / "manifest.json"
    m_path.write_text(json.dumps(manifest, indent=2))
    if s3:
        s3.upload_file(str(m_path), args.bucket, f"raw/_manifests/sample_{args.sample}.json")

    failed = [x for x in manifest["files"] if x["status"] != "ok"]
    log.info("Done: %d ok, %d failed", len(manifest["files"]) - len(failed), len(failed))


if __name__ == "__main__":
    main()
