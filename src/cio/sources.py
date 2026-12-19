"""Registry of the public sources this project uses.

Every source is aggregate, published for reuse, and downloadable without
an account. The snapshot written by ``cio fetch`` keeps the publisher's
column names and values; only rows outside the project's scope are dropped,
and the filter is recorded here so it can be audited.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RAW_DIR = ROOT / "data" / "raw"
MARTS_DIR = ROOT / "data" / "marts"
OUT_DIR = ROOT / "outputs"

STATCAN_LICENCE = "Statistics Canada Open Licence (https://www.statcan.gc.ca/en/reference/licence)"
OGL_CANADA = "Open Government Licence - Canada (https://open.canada.ca/en/open-government-licence-canada)"

# Diseases kept from the CNDSS extract: those prevented by vaccines in the
# routine Canadian schedule. Names are as published, including the stray
# whitespace the staging model trims.
VPD_DISEASES = (
    "Chickenpox",
    "Congenital Rubella Syndrome",
    "Diphtheria",
    "Haemophilus influenzae Disease, type b, Invasive",
    "Hepatitis B",
    "Influenza, Laboratory Confirmed",
    "Measles",
    "Meningococcal Disease, Invasive",
    "Mumps",
    "Pertussis",
    "Pneumococcal Disease, Invasive",
    "Poliomyelitis",
    "Rubella",
    "Tetanus",
)


@dataclass(frozen=True)
class Source:
    key: str
    title: str
    publisher: str
    licence: str
    landing_page: str
    kind: str  # "statcan_wds" or "csv"
    snapshot: str  # file name under data/raw
    product_id: int | None = None
    url: str | None = None
    encoding: str = "utf-8-sig"
    keep: dict[str, tuple[str, ...]] = field(default_factory=dict)  # column -> allowed values

    @property
    def snapshot_path(self) -> Path:
        return RAW_DIR / self.snapshot


SOURCES: dict[str, Source] = {
    "cnics": Source(
        key="cnics",
        title="Vaccine coverage estimates for recommended vaccines in children and pregnant women "
        "(Childhood National Immunization Coverage Survey)",
        publisher="Statistics Canada, table 13-10-0870-01",
        licence=STATCAN_LICENCE,
        landing_page="https://www150.statcan.gc.ca/t1/tbl1/en/tv.action?pid=1310087001",
        kind="statcan_wds",
        snapshot="statcan_13100870.csv",
        product_id=13100870,
    ),
    "cchs_flu": Source(
        key="cchs_flu",
        title="Health characteristics, annual estimates (Canadian Community Health Survey): "
        "influenza immunization in the past 12 months",
        publisher="Statistics Canada, table 13-10-0096-01",
        licence=STATCAN_LICENCE,
        landing_page="https://www150.statcan.gc.ca/t1/tbl1/en/tv.action?pid=1310009601",
        kind="statcan_wds",
        snapshot="statcan_13100096_flu.csv",
        product_id=13100096,
        keep={"Indicators": ("Influenza immunization in the past 12 months",)},
    ),
    "cndss": Source(
        key="cndss",
        title="Canadian Notifiable Disease Surveillance System: reported cases and rates, 1924-2016",
        publisher="Public Health Agency of Canada",
        licence=OGL_CANADA,
        landing_page="https://open.canada.ca/data/en/dataset/f2a711f9-be80-4b98-a205-8ac9e5e0d126",
        kind="csv",
        snapshot="phac_cndss_vpd.csv",
        url="https://health.canada.ca/apps/open-data/cndss/extract-1924-2016-en.csv",
        encoding="latin-1",
        keep={"disease": VPD_DISEASES},
    ),
}

WDS = "https://www150.statcan.gc.ca/t1/wds/rest"
