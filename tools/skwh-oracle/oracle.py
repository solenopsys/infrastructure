#!/usr/bin/env python3
"""Local prototype of the SLEN electricity price oracle (stdlib only)."""

from __future__ import annotations

import argparse
import csv
import html.parser
import json
import math
import re
import statistics
import sys
import unicodedata
import urllib.parse
import urllib.request
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent
DATA = ROOT / "data"
EUROSTAT_URL = "https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data/nrg_pc_205"
EMBER_CSV_URL = "https://files.ember-energy.org/public-downloads/generation/outputs/release_generation_yearly_global.csv"
GPP_CURRENT_URL = "https://www.globalpetrolprices.com/electricity_prices/"

# Common names and ISO-3 codes found in Ember releases -> Eurostat ISO-2 codes.
COUNTRIES = {
    "ARG": "AR", "AUS": "AU", "AUT": "AT", "BEL": "BE", "BGD": "BD",
    "BRA": "BR", "CAN": "CA", "CHE": "CH", "CHL": "CL", "CHN": "CN",
    "COL": "CO", "CZE": "CZ", "DEU": "DE", "DNK": "DK", "EGY": "EG",
    "ESP": "ES", "FIN": "FI", "FRA": "FR", "GBR": "UK", "GRC": "EL",
    "HUN": "HU", "IDN": "ID", "IND": "IN", "IRN": "IR", "IRQ": "IQ",
    "IRL": "IE", "ISR": "IL", "ITA": "IT", "JPN": "JP", "KAZ": "KZ",
    "KOR": "KR", "MEX": "MX", "MYS": "MY", "NGA": "NG", "NLD": "NL",
    "NOR": "NO", "NZL": "NZ", "PAK": "PK", "PER": "PE", "PHL": "PH",
    "POL": "PL", "PRT": "PT", "ROU": "RO", "RUS": "RU", "SAU": "SA",
    "SGP": "SG", "SWE": "SE", "THA": "TH", "TUR": "TR", "TWN": "TW",
    "UKR": "UA", "USA": "US", "VNM": "VN", "ZAF": "ZA",
    "UNITED STATES": "US", "UNITED STATES OF AMERICA": "US",
    "UNITED KINGDOM": "UK", "CZECHIA": "CZ", "CZECH REPUBLIC": "CZ",
    "GERMANY": "DE", "FRANCE": "FR", "ITALY": "IT", "SPAIN": "ES",
    "POLAND": "PL", "NETHERLANDS": "NL", "SWEDEN": "SE", "NORWAY": "NO",
    "FINLAND": "FI", "DENMARK": "DK", "BELGIUM": "BE", "AUSTRIA": "AT",
    "PORTUGAL": "PT", "GREECE": "EL", "IRELAND": "IE", "ROMANIA": "RO",
    "HUNGARY": "HU", "BULGARIA": "BG", "SLOVAKIA": "SK", "CROATIA": "HR",
    "SLOVENIA": "SI", "LITHUANIA": "LT", "LATVIA": "LV", "ESTONIA": "EE",
    "LUXEMBOURG": "LU", "CYPRUS": "CY", "MALTA": "MT", "ICELAND": "IS",
    "SWITZERLAND": "CH", "TÜRKIYE": "TR", "TURKEY": "TR", "CHINA": "CN",
    "INDIA": "IN", "JAPAN": "JP", "BRAZIL": "BR", "CANADA": "CA",
    "AUSTRALIA": "AU", "SOUTH KOREA": "KR", "REPUBLIC OF KOREA": "KR",
    "UKRAINE": "UA", "SERBIA": "RS", "TÜRKIYE": "TR",
}


def country_code(value: str) -> str:
    key = " ".join(value.strip().upper().replace("_", " ").split())
    if len(key) == 2 and key.isalpha():
        return key
    return COUNTRIES.get(key, "")


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8-sig") as handle:
        return list(csv.DictReader(handle))


def field(row: dict[str, str], *names: str) -> str:
    indexed = {k.strip().lower(): v for k, v in row.items() if k}
    for name in names:
        if name.lower() in indexed and indexed[name.lower()] is not None:
            return str(indexed[name.lower()]).strip()
    return ""


def number(value: str) -> float | None:
    try:
        result = float(value.replace(",", ""))
        return result if math.isfinite(result) else None
    except (ValueError, AttributeError):
        return None


def normalize_name(value: str) -> str:
    value = unicodedata.normalize("NFKD", value).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "", value)


GPP_TO_EMBER = {
    "UK": "United Kingdom", "USA": "United States", "Czech Republic": "Czechia",
    "Cape Verde": "Cabo Verde", "Ivory Coast": "Côte d'Ivoire", "Swaziland": "Eswatini",
    "N. Maced.": "North Macedonia", "Dom. Rep.": "Dominican Republic",
    "Bosnia & Herz.": "Bosnia and Herzegovina", "UAE": "United Arab Emirates",
    "Turkey": "Türkiye", "DR Congo": "Democratic Republic of the Congo",
    "Trinidad & Tobago": "Trinidad and Tobago", "Burma": "Myanmar",
}


class TableParser(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.table_depth = 0
        self.in_row = False
        self.in_cell = False
        self.cell_text = ""
        self.row = []
        self.rows = []

    def handle_starttag(self, tag, attrs):
        if tag == "table":
            self.table_depth += 1
        elif self.table_depth and tag == "tr":
            self.in_row, self.row = True, []
        elif self.table_depth and self.in_row and tag in {"td", "th"}:
            self.in_cell, self.cell_text = True, ""

    def handle_data(self, data):
        if self.in_cell:
            self.cell_text += data

    def handle_endtag(self, tag):
        if self.table_depth and tag in {"td", "th"} and self.in_cell:
            self.row.append(" ".join(self.cell_text.split()))
            self.in_cell = False
        elif self.table_depth and tag == "tr" and self.in_row:
            self.rows.append(self.row)
            self.in_row = False
        elif tag == "table":
            self.table_depth -= 1


def load_generation(path: Path) -> dict[tuple[str, int], float]:
    """Read normalized generation.csv or Ember's long-format CSV."""
    out: dict[tuple[str, int], float] = defaultdict(float)
    for row in read_csv(path):
        country = country_code(field(row, "country_code", "area code", "area code (iso3)", "iso3", "iso 3 code", "country", "area"))
        year = number(field(row, "year", "date"))
        if not country or year is None:
            continue
        source = field(row, "electricity source")
        if source and source.strip().lower() not in {"total generation", "total", "all sources", "total electricity generation"}:
            continue
        value = number(field(row, "generation_twh", "generation (twh)", "generation"))
        if value is not None and value > 0:
            out[(country, int(year))] += value
    if not out:
        raise ValueError(f"No generation observations found in {path}; expected a country, year and generation (TWh) column.")
    return dict(out)


def load_prices(path: Path) -> list[dict]:
    """Read normalized country,period,price,currency CSV; prices must be per MWh."""
    observations = []
    for row in read_csv(path):
        country = country_code(field(row, "country_code", "geo", "country"))
        period = field(row, "period", "time")
        price = number(field(row, "price_per_mwh", "price", "value"))
        currency = field(row, "currency") or "EUR"
        if not country or not period or price is None or price <= 0:
            continue
        # Eurostat API observations are EUR/kWh. File input contract is price/MWh.
        unit = field(row, "unit")
        if unit.lower() in {"eur/kwh", "€/kwh"}:
            price *= 1000
        observations.append({"country": country, "period": period, "price": price, "currency": currency})
    if not observations:
        raise ValueError(f"No price observations found in {path}; expected country, period, price_per_mwh, currency columns.")
    return observations


def fetch_eurostat(output: Path, consumption_band: str = "MWH2000-19999", tax: str = "I_TAX") -> int:
    """Download Eurostat non-household price observations and write normalized CSV."""
    params = {
        "lang": "en", "freq": "S", "siec": "E7000", "unit": "KWH",
        "nrg_cons": consumption_band, "tax": tax, "currency": "EUR",
    }
    url = EUROSTAT_URL + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": "SLEN-oracle-prototype/0.1"})
    with urllib.request.urlopen(req, timeout=60) as response:
        payload = json.load(response)
    dims = payload["id"]
    sizes = payload["size"]
    categories = payload["dimension"]
    indices = [categories[d]["category"].get("index", {}) for d in dims]
    values = payload.get("value", {})
    output.parent.mkdir(parents=True, exist_ok=True)
    count = 0
    with output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.writer(handle)
        writer.writerow(["country_code", "period", "price_per_mwh", "currency", "source"])
        for flat_index, raw in values.items():
            n = int(flat_index)
            coords = [0] * len(sizes)
            for pos in range(len(sizes) - 1, -1, -1):
                coords[pos] = n % sizes[pos]
                n //= sizes[pos]
            code = {dim: next((key for key, ix in indices[i].items() if ix == coords[i]), "")
                    for i, dim in enumerate(dims)}
            if code.get("currency") != "EUR":
                continue
            geo = code.get("geo", "")
            if geo not in {"EU27_2020", "EA20", "EA21"}:
                country = country_code(geo)
                if not country:
                    continue
            else:
                continue
            period = code.get("time", "")
            try:
                value = float(raw)
            except (TypeError, ValueError):
                continue
            # Eurostat stores EUR/kWh; the oracle contract is EUR/MWh.
            writer.writerow([country, period, f"{value * 1000:.6f}", "EUR", "Eurostat nrg_pc_205"])
            count += 1
    return count


def fetch_gpp_prices(output: Path) -> int:
    """Collect publicly displayed country prices from GlobalPetrolPrices' current page."""
    req = urllib.request.Request(GPP_CURRENT_URL, headers={"User-Agent": "Mozilla/5.0 SLEN-oracle-prototype/0.1"})
    with urllib.request.urlopen(req, timeout=45) as response:
        page = response.read().decode("utf-8", "replace")
    parser = TableParser()
    parser.feed(page)
    rows = []
    for row in parser.rows:
        if len(row) != 3 or row[0].lower() in {"countries", "country"}:
            continue
        residential, industrial = number(row[1]), number(row[2])
        if residential is None:
            continue
        rows.append((GPP_TO_EMBER.get(row[0], row[0]), residential * 1000,
                     industrial * 1000 if industrial is not None else ""))
    if len(rows) < 50:
        raise ValueError(f"GlobalPetrolPrices page format changed or returned too few countries ({len(rows)}).")
    update = re.search(r"Q[1-4] 20\d{2} update", page)
    reference = re.search(r"2023[–-]2026 average", page)
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.writer(handle)
        writer.writerow(["country", "residential_usd_mwh", "industrial_usd_mwh", "price_reference", "page_update", "source"])
        for country, residential, industrial in rows:
            writer.writerow([country, f"{residential:.3f}", industrial if industrial == "" else f"{industrial:.3f}",
                             "2023-2026 average" if reference else "page table average", update.group(0) if update else "latest page",
                             GPP_CURRENT_URL])
    return len(rows)


def load_global_generation(path: Path) -> tuple[dict[tuple[str, int], float], dict[int, float]]:
    by_country: dict[tuple[str, int], float] = defaultdict(float)
    totals: dict[int, float] = defaultdict(float)
    for row in read_csv(path):
        area = field(row, "area")
        year = number(field(row, "year"))
        iso3 = field(row, "iso 3 code", "iso3", "country_code")
        source = field(row, "electricity source")
        generation = number(field(row, "generation (twh)", "generation_twh", "generation"))
        if not area or not iso3 or year is None or generation is None:
            continue
        if source and source.strip().lower() not in {"total generation", "total", "all sources"}:
            continue
        key = (normalize_name(area), int(year))
        by_country[key] += generation
        totals[int(year)] += generation
    if not by_country:
        raise ValueError(f"No global Ember total generation rows found in {path}.")
    return dict(by_country), dict(totals)


def calculate_global_current(generation: dict[tuple[str, int], float], totals: dict[int, float],
                             price_path: Path, min_coverage: float = 0.90) -> dict:
    price_rows = read_csv(price_path)
    if not price_rows:
        raise ValueError(f"No global prices found in {price_path}.")
    weight_year = max(year for _, year in generation)
    generation_year = {name: value for (name, year), value in generation.items() if year == weight_year}
    total_generation = totals[weight_year]
    residential_sum = industrial_sum = 0.0
    residential_covered = industrial_covered = 0.0
    residential_count = industrial_count = 0
    china = None
    for row in price_rows:
        name = normalize_name(GPP_TO_EMBER.get(field(row, "country"), field(row, "country")))
        weight = generation_year.get(name)
        if weight is None:
            continue
        household = number(field(row, "residential_usd_mwh"))
        business = number(field(row, "industrial_usd_mwh"))
        if household is not None:
            residential_sum += household * weight
            residential_covered += weight
            residential_count += 1
        if business is not None:
            industrial_sum += business * weight
            industrial_covered += weight
            industrial_count += 1
        if name == "china":
            china = {"generation_twh": weight, "residential_usd_mwh": household,
                     "industrial_usd_mwh": business}
    household_coverage = residential_covered / total_generation
    industrial_coverage = industrial_covered / total_generation
    if min(household_coverage, industrial_coverage) < min_coverage:
        raise ValueError(f"Global tariff coverage below threshold: household {household_coverage:.1%}, industrial {industrial_coverage:.1%}.")
    metadata = price_rows[0]
    snapshot = {
        "period": metadata.get("page_update", "latest"),
        "price_reference": metadata.get("price_reference", "published country averages"),
        "unit": "USD/MWh",
        "weight_year": weight_year,
        "method": "country generation-weighted mean; weights from Ember total generation",
        "residential": {
            "value": residential_sum / residential_covered,
            "countries": residential_count,
            "generation_coverage": household_coverage,
            "covered_generation_twh": residential_covered,
        },
        "industrial": {
            "value": industrial_sum / industrial_covered,
            "countries": industrial_count,
            "generation_coverage": industrial_coverage,
            "covered_generation_twh": industrial_covered,
            "benchmark": "GlobalPetrolPrices public business tariff, 1,000,000 kWh/year",
        },
        "china": china,
        "source": "GlobalPetrolPrices country tariff table + Ember global generation CSV",
        "version": 1,
        "generated_at": datetime.now(timezone.utc).isoformat(),
    }
    if china and china["generation_twh"]:
        snapshot["china"]["generation_share_of_world"] = china["generation_twh"] / total_generation
    return snapshot


def fetch_ember(output: Path) -> int:
    """Download Ember's public yearly global CSV (no API key required)."""
    req = urllib.request.Request(EMBER_CSV_URL, headers={"User-Agent": "SLEN-oracle-prototype/0.1"})
    output.parent.mkdir(parents=True, exist_ok=True)
    with urllib.request.urlopen(req, timeout=90) as response, output.open("wb") as handle:
        handle.write(response.read())
    # Parse now so a changed/unexpected file cannot silently replace good local data.
    return len(load_generation(output))


def calculate(generation: dict[tuple[str, int], float], prices: list[dict], min_coverage: float) -> list[dict]:
    total_by_year: dict[int, float] = defaultdict(float)
    for (_, year), twh in generation.items():
        total_by_year[year] += twh
    grouped: dict[str, list[dict]] = defaultdict(list)
    for price in prices:
        grouped[price["period"]].append(price)
    results = []
    for period, rows in sorted(grouped.items()):
        # Periods are Eurostat half-years or user-supplied YYYY-Qn / YYYY-Sn.
        year = int(period[:4])
        weighted_sum = covered_twh = 0.0
        included = 0
        for row in rows:
            twh = generation.get((row["country"], year))
            if twh is None:
                continue
            weighted_sum += row["price"] * twh
            covered_twh += twh
            included += 1
        total = total_by_year.get(year, 0.0)
        coverage = covered_twh / total if total else 0.0
        if covered_twh and coverage >= min_coverage:
            results.append({"period": period, "value": weighted_sum / covered_twh,
                            "countries": included, "covered_generation_twh": covered_twh,
                            "total_generation_twh": total, "coverage": coverage})
    return results


def calculate_current(generation: dict[tuple[str, int], float], prices: list[dict],
                      min_coverage: float, max_weight_lag: int = 1) -> dict:
    """Latest price observation period, using the latest available annual generation weights."""
    if not prices or not generation:
        raise ValueError("Current index needs both generation and price observations.")
    period = max(row["period"] for row in prices)
    period_year = int(period[:4])
    available_years = [year for _, year in generation if year <= period_year]
    if not available_years:
        raise ValueError(f"No generation weights are available for {period}.")
    weight_year = max(available_years)
    if period_year - weight_year > max_weight_lag:
        raise ValueError(f"Latest generation weights are {period_year - weight_year} years old; maximum allowed lag is {max_weight_lag}.")
    all_weights = {country: value for (country, year), value in generation.items() if year == weight_year}
    total = sum(all_weights.values())
    period_prices = [row for row in prices if row["period"] == period]
    weighted = covered = 0.0
    included = 0
    for row in period_prices:
        weight = all_weights.get(row["country"])
        if weight is None:
            continue
        weighted += row["price"] * weight
        covered += weight
        included += 1
    coverage = covered / total if total else 0.0
    if not covered or coverage < min_coverage:
        raise ValueError(f"Latest period {period} has only {coverage:.1%} generation coverage; required {min_coverage:.1%}.")
    return {
        "period": period,
        "value": weighted / covered,
        "unit": "EUR/MWh",
        "countries": included,
        "generation_weight_year": weight_year,
        "covered_generation_twh": covered,
        "total_generation_twh": total,
        "coverage": coverage,
        "method": "generation-weighted industrial price; latest available generation year held constant",
        "source": "Eurostat nrg_pc_205 + Ember yearly generation",
        "version": 1,
        "generated_at": datetime.now(timezone.utc).isoformat(),
    }


def backtest(index_rows: list[dict], base_cap: float, elasticity: float,
             min_cap: float, max_cap: float) -> tuple[list[dict], dict]:
    if not index_rows:
        raise ValueError("No periods met the minimum generation-coverage threshold.")
    baseline = statistics.median([row["value"] for row in index_rows])
    history_peak = index_rows[0]["value"]
    prior = None
    changes = []
    cumulative_issuance = 0.0
    sim = []
    for row in index_rows:
        value = row["value"]
        cap = min(max_cap, max(min_cap, base_cap * (baseline / value) ** elasticity))
        cumulative_issuance += cap
        history_peak = max(history_peak, value)
        drawdown = value / history_peak - 1
        if prior is not None:
            changes.append(value / prior - 1)
        prior = value
        sim.append({**row, "emission_cap": cap, "cumulative_cap": cumulative_issuance,
                    "drawdown": drawdown})
    volatility = statistics.stdev(changes) * math.sqrt(2) if len(changes) > 1 else 0.0
    summary = {
        "periods": len(sim), "median_index_eur_mwh": baseline,
        "annualized_volatility": volatility,
        "max_drawdown": min(row["drawdown"] for row in sim),
        "mean_generation_coverage": statistics.mean(row["coverage"] for row in sim),
        "cumulative_cap": cumulative_issuance,
    }
    return sim, summary


def write_outputs(rows: list[dict], simulated: list[dict], summary: dict, out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    with (out_dir / "index.csv").open("w", newline="", encoding="utf-8") as handle:
        columns = ["period", "value", "countries", "covered_generation_twh", "total_generation_twh", "coverage"]
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        for row in rows:
            writer.writerow({**row, "value": f"{row['value']:.6f}", "coverage": f"{row['coverage']:.6f}"})
    with (out_dir / "backtest.csv").open("w", newline="", encoding="utf-8") as handle:
        columns = ["period", "value", "coverage", "emission_cap", "cumulative_cap", "drawdown"]
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        for row in simulated:
            writer.writerow({k: (f"{row[k]:.8f}" if isinstance(row[k], float) else row[k]) for k in columns})
    publication = {
        "period": rows[-1]["period"], "unit": "EUR/MWh", "value": round(rows[-1]["value"], 6),
        "countries": rows[-1]["countries"], "coverage": round(rows[-1]["coverage"], 6),
        "method": "generation-weighted arithmetic mean over priced countries",
        "version": 1, "source": "Ember generation + price CSV/API inputs",
        "generated_at": datetime.now(timezone.utc).isoformat(),
    }
    (out_dir / "publication.json").write_text(json.dumps(publication, indent=2) + "\n", encoding="utf-8")
    (out_dir / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")


def write_current(snapshot: dict, output: Path) -> None:
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(snapshot, indent=2) + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Prototype SLEN electricity-price oracle")
    sub = parser.add_subparsers(dest="command", required=True)
    ember = sub.add_parser("fetch-ember", help="Download Ember's open global yearly generation CSV")
    ember.add_argument("--output", type=Path, default=DATA / "ember-yearly.csv")
    gpp = sub.add_parser("fetch-global-prices", help="Collect public global residential and business price table")
    gpp.add_argument("--output", type=Path, default=DATA / "global-prices.csv")
    fetch = sub.add_parser("fetch-eurostat", help="Download open non-household electricity prices")
    fetch.add_argument("--output", type=Path, default=DATA / "prices_eurostat.csv")
    fetch.add_argument("--band", default="MWH2000-19999", help="Eurostat consumption band; default approximates 7.5 GWh/year")
    fetch.add_argument("--tax", default="I_TAX", help="Eurostat tax treatment; I_TAX includes taxes")
    current = sub.add_parser("current", help="Publish one latest available index value")
    current.add_argument("--generation", type=Path, default=DATA / "ember-yearly.csv")
    current.add_argument("--prices", type=Path, default=DATA / "global-prices.csv")
    current.add_argument("--out", type=Path, default=ROOT / "out" / "current.json")
    current.add_argument("--min-coverage", type=float, default=0.90)
    run = sub.add_parser("run", help="Calculate index and simulate emission caps")
    run.add_argument("--generation", type=Path, default=ROOT / "fixtures" / "generation.csv")
    run.add_argument("--prices", type=Path, default=ROOT / "fixtures" / "prices.csv")
    run.add_argument("--out", type=Path, default=ROOT / "out")
    run.add_argument("--min-coverage", type=float, default=0.10)
    run.add_argument("--base-cap", type=float, default=1_000_000, help="Reference issuance ceiling per half-year (SLEN units)")
    run.add_argument("--elasticity", type=float, default=1.0, help="Cap sensitivity to energy-price index")
    run.add_argument("--min-cap", type=float, default=0)
    run.add_argument("--max-cap", type=float, default=2_000_000)
    args = parser.parse_args()
    try:
        if args.command == "fetch-ember":
            n = fetch_ember(args.output)
            print(f"Saved Ember CSV ({n} country-year observations) to {args.output}")
            return 0
        if args.command == "fetch-global-prices":
            n = fetch_gpp_prices(args.output)
            print(f"Saved public household/business prices for {n} countries to {args.output}")
            return 0
        if args.command == "fetch-eurostat":
            n = fetch_eurostat(args.output, args.band, args.tax)
            print(f"Saved {n} observations to {args.output}")
            return 0
        if args.command == "current":
            if not 0 <= args.min_coverage <= 1:
                raise ValueError("--min-coverage must be between 0 and 1")
            generation, totals = load_global_generation(args.generation)
            snapshot = calculate_global_current(generation, totals, args.prices, args.min_coverage)
            write_current(snapshot, args.out)
            print(f"{snapshot['period']} / {snapshot['price_reference']}")
            for key, label in (("residential", "Household"), ("industrial", "Industrial")):
                part = snapshot[key]
                print(f"{label}: ${part['value']:.2f} {snapshot['unit']} ({part['countries']} countries; {part['generation_coverage']:.1%} generation coverage)")
            china = snapshot.get("china")
            if china:
                print(f"China: ${china['residential_usd_mwh']:.2f} / ${china['industrial_usd_mwh']:.2f} per MWh; {china['generation_share_of_world']:.1%} of generation")
            print(f"Snapshot: {args.out}")
            return 0
        if not 0 <= args.min_coverage <= 1:
            raise ValueError("--min-coverage must be between 0 and 1")
        if args.base_cap < 0 or args.min_cap < 0 or args.max_cap < args.min_cap:
            raise ValueError("cap parameters must satisfy 0 <= min-cap <= max-cap and base-cap >= 0")
        generation = load_generation(args.generation)
        prices = load_prices(args.prices)
        indices = calculate(generation, prices, args.min_coverage)
        simulated, summary = backtest(indices, args.base_cap, args.elasticity, args.min_cap, args.max_cap)
        write_outputs(indices, simulated, summary, args.out)
        print(f"Index: {args.out / 'index.csv'}")
        print(f"Backtest: {args.out / 'backtest.csv'}")
        print(json.dumps(summary, indent=2))
        return 0
    except (OSError, ValueError, KeyError, urllib.error.URLError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
