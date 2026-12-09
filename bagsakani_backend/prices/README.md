# prices — reference prices for the whole Philippines

Every price shown in BagsakAni comes from a published report, or from
BagsakAni's own completed sales. Nothing is averaged across areas, filled in
or estimated, with one exception: the *suggested farm price* when PSA has no
recent farmgate figure. That suggestion is labelled `Estimate: 70% of …`.

## Where a price applies

Each `PriceObservation` has a `level` (`MUNICIPALITY`, `PROVINCE`, `REGION`
or `NATIONAL`) and PSGC codes (`region_code`, `province_code`,
`municipality_code`). The codes are plain 10-digit strings, not foreign keys.

`areas.py` resolves codes and names. It uses the bundled
`data/psgc_areas.json`: 17 regions, 81 provinces and 1,634 cities and
municipalities, taken from a psgc.gitlab.io copy of the PSA PSGC. That list
was made before the 2024 Negros Island Region. Once the official PSGC tables
exist, set `PRICES_AREA_RESOLVER` to a function `code -> Area | None` that
reads them.

## How the answer is chosen

`GET /api/prices/<commodity_code>/?municipality=<PSGC>`

You can send `province=`, `region=` or `lat=&lng=` instead of `municipality=`.
For `lat`/`lng`, only towns with a boundary polygon on file can be found:
today these are the eight LGUs of Iloilo's 4th district.

For each price type (retail, farmgate), the API looks at levels from the most
local outward: town, then province, then region, then the Philippines. It
uses the first level with a recent report. If every report is old, it uses
the most local one and marks it `stale: true`.

Retail has no national level. No source publishes a national retail price,
and the "national" DA index covers only NCR markets. So a town in Davao gets
`retail: null`. It is never given Manila's price.

```json
{
  "commodity": "tomato",
  "area": {"municipality_code": "0603016000", "municipality": "Dingle",
           "province_code": "0603000000", "province": "Iloilo",
           "region_code": "0600000000", "region": "Western Visayas"},
  "retail": {
    "level": "REGION", "area_code": "0600000000", "area": "Western Visayas",
    "source": "DA", "feed": "da_r6", "publisher": "DA Western Visayas",
    "label": "DA Western Visayas, regional, Dec 9",
    "low": "60.00", "high": "120.00", "prevailing": "90.33", "unit": "kg",
    "date": "2026-12-09", "market": "Western Visayas",
    "source_url": "https://drive.google.com/file/d/…/view", "stale": false
  },
  "farmgate": {"level": "PROVINCE", "label": "PSA farmgate, Iloilo (provincial), Sep 2026", "…": "same keys"},
  "marketplace": null,
  "suggested_farm_price": {"low": "44.03", "high": "44.03", "unit": "kg",
                           "basis": "psa_farmgate", "label": "PSA farmgate, Iloilo (provincial), Sep 2026"},
  "ceiling": null,
  "stale": false
}
```

* `prevailing` can be `null` while `low`/`high` are set. This happens with
  DA Cordillera province rows, which publish only a low and a high. Show the
  range.
* `marketplace` is BagsakAni's own price for the town. It is the median of
  orders completed in the last `PRICES_MARKETPLACE_DAYS` days. It appears only
  when at least `PRICES_MARKETPLACE_MIN_ORDERS` orders were completed. It uses
  the commodity's default unit and adds `orders`.
* `ceiling` holds `{kind, max, unit, area_code, area, valid_to, source_note}`.
  It is the strictest SRP or price freeze in force for the place: either a
  national one (blank `area_code`) or one declared for the region, province
  or town.
* With no location, `area` and `retail` are `null`. Instead,
  `regional_retail` lists the latest DA price of every region that has one.
* A bad code or an unmatched point returns 400. An unknown commodity returns
  404. Responses are cached publicly for 15 minutes.

### Listings

The product serializer checks the listing's own town and province:

* A price above an SRP or freeze for that place is refused with 400 on
  `price`.
* A price more than `PRICE_WARNING_ABOVE_DA_PERCENT` above the highest recent
  market price for that place gets a warning. The warning names the reference
  (`price_check.reference`). A listing in a region with no DA source gets no
  warning.

## Sources (checked by hand on 2026-12-09)

| Region | PSGC | Daily DA source | Status |
|---|---|---|---|
| NCR | 1300000000 | `da.gov.ph/price-monitoring/` PDF (25 wet markets) | **Working**: 238 lines, Dec 8 |
| CAR | 1400000000 | Public Drive folder (year → month) | **Working**: low/high per province (Abra, Apayao, Benguet, Ifugao, Kalinga, Mt. Province), Baguio City as a city, plus the regional prevailing price; 750 lines |
| I Ilocos | 0100000000 | `ilocos.da.gov.ph/wp-content/uploads/...DPI-Ilocos-Region.pdf` | Not automated: no current listing page; newest found Jan 2026 |
| II Cagayan Valley | 0200000000 | Page linking monthly Drive folders | **Working**: 162 lines |
| III Central Luzon | 0300000000 | Drive folder (month → "Agri-Fishery Commodities") | **Working**: 85 lines |
| IV-A CALABARZON | 0400000000 | `calabarzon.da.gov.ph/da-calabarzon-bantay-presyo/` | Not automated: links only single files; newest seen Sept 2026 |
| MIMAROPA | 1700000000 | Drive folder (month) | **Working**: 120 lines (low/high/average) |
| V Bicol | 0500000000 | `bicol.da.gov.ph/bantay-presyo/` | Not machine-readable: posted as JPG images |
| VI Western Visayas | 0600000000 | Drive folder | **Working**: 159 lines, Dec 9 |
| VII Central Visayas | 0700000000 | None found (Facebook posts only) | None |
| VIII Eastern Visayas | 0800000000 | None found on `easternvisayas.da.gov.ph` | None |
| IX Zamboanga Peninsula | 0900000000 | `zambo.da.gov.ph` unreachable | None |
| X Northern Mindanao | 1000000000 | `cagayandeoro.da.gov.ph/index.php/price-index/` | Not automated yet: format not checked |
| XI Davao | 1100000000 | None found | None |
| XII SOCCSKSARGEN | 1200000000 | `rfo12.da.gov.ph` posts "Average Daily Price Index…" | Not automated: the site did not answer our client |
| XIII Caraga | 1600000000 | `caraga.da.gov.ph/agri-price-watch` per-market PDFs | Not automated: market (town) level, but about a month behind (newest Nov 6) |
| NIR | — | `nir.da.gov.ph` HTTP 503 | None |
| BARMM | 1900000000 | Not checked | — |

Other sources:

* **PSA OpenSTAT farmgate** (`psa`): covers every region, every province,
  and the cities PSA reports separately (Davao, Zamboanga, Butuan, Puerto
  Princesa, Bacolod). It comes from 10 PXWeb tables: crops and livestock are
  monthly and fisheries quarterly. Data runs about 2–3 months behind; the
  newest period on Dec 9 was Sep 2026. The last `PRICES_PSA_MONTHS_KEPT`
  months are kept, about 43,500 rows. The Negros Island Region block is
  skipped because it repeats provinces already listed under their old
  regions.
* **LOCAL_MAO**: municipal or provincial agriculture office market reports.
  Officers enter them in the MAO/PAO portal through
  `services.record_local_report(commodity, area, date, unit, officer, …)`.
  A recent town report beats every wider area.
* **MARKETPLACE**: computed on request from completed orders and not stored.
  See above.

In regions with no DA daily source, PSA farmgate (by province), MAO reports
and BagsakAni sales still answer. Retail stays `null` there until a source
exists.

Linking report lines to the catalogue uses `Commodity.price_aliases` (see
`matching.py`):

* `DA:` matches a substring of `SECTION > row`.
* `R6:` matches the start of the row.
* `PSA:` matches the exact label.

A line that says "Imported" never matches a local commodity. After you edit
aliases, run `fetch_prices --relink`.

## Running the fetch

```sh
python manage.py fetch_prices                 # every feed (~2 min; PSA is most of it)
python manage.py fetch_prices --feed da_r6    # one feed; repeatable
python manage.py fetch_prices --list          # feeds and regions
python manage.py fetch_prices --feed da_car --pdf saved.pdf   # backfill a saved PDF
python manage.py fetch_prices --relink
```

Each feed runs on its own and gets its own `FetchRun` row, visible under
Prices → Fetch runs in the admin. One region's site being down never stops
the others. The command exits non-zero only when every feed failed. Re-runs
update rows and never create duplicates.

**Schedule** (Asia/Manila; the DA offices post the day's index in the
morning):

* DA feeds daily at 10:00 and again at 15:00 for late posters:
  `fetch_prices --feed da_ncr --feed da_car --feed da_r2 --feed da_r3 --feed da_r4b --feed da_r6`
* PSA weekly, Monday 11:00: `fetch_prices --feed psa`

On Render, use a Cron Job service with the web service's environment,
schedule `0 2,7 * * *` (UTC) for DA and `0 3 * * 1` for PSA. A system cron
or GitHub Actions calling the same command also works.

To add a region when its office starts publishing, add an entry to
`regions.DA_SOURCES` with `fetch` = `drive` / `page_drive` / `da_national`
and a parser in `fetchers/parsers.PARSERS`. Save one real report under
`fixtures/` and add a parser test.

## Settings

| Setting | Default | Meaning |
|---|---|---|
| `PRICE_WARNING_ABOVE_DA_PERCENT` | 20 | Warn a listing this far above the local market high |
| `PRICES_RETAIL_MAX_AGE_DAYS` | 7 | Older retail reports are stale; the API looks wider |
| `PRICES_FARMGATE_MAX_AGE_DAYS` | 150 | The same for PSA farmgate |
| `PRICES_FARMGATE_SHARE_OF_RETAIL` | per group | Assumed farmgate share of retail for the estimate; **not official** |
| `PRICES_MARKETPLACE_DAYS` / `_MIN_ORDERS` | 14 / 5 | BagsakAni sales window and minimum orders |
| `PRICES_DA_DRIVE_FOLDERS` | `{}` | Override a region's Drive folder id |
| `PRICES_AREA_RESOLVER` | `''` | Dotted path to the official PSGC lookup |
| `PRICES_PSA_MONTHS_KEPT` | 6 | PSA months stored per fetch |
| `PRICES_PSA_PAUSE_SECONDS` | 0.5 | Pause between PSA calls (PXWeb rate limit) |
| `DA_NATIONAL_PRICE_PAGE`, `PSA_OPENSTAT_API`, `PRICES_HTTP_TIMEOUT` | | Endpoints and timeout |

No API keys are used. Drive folders are read through Drive's public folder
view, and the key embedded in DA pages is never used.
