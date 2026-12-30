<<<<<<< HEAD
# AWS dbt Snowflake — Airbnb Analytics Pipeline

An end-to-end **Medallion Architecture (Bronze → Silver → Gold)** ELT project built with **dbt Core** and **Snowflake** on Airbnb data (`bookings`, `listings`, and `hosts`). It includes incremental silver models, reusable Jinja macros, metadata-driven SQL generation for the One Big Table (`obt`) and Fact table (`fact`), ephemeral staging views, and **SCD Type 2 snapshots** for dimension history tracking.

---

## Architecture & Data Lineage

```mermaid
flowchart LR
    subgraph SRC["Snowflake Source (AIRBNB.staging)"]
        S_B["bookings"]
        S_L["listings"]
        S_H["hosts"]
    end

    subgraph TEST["Data Tests"]
        T_SRC["source_tests.sql (severity: warn)"]
    end

    subgraph BRONZE["Bronze Layer (AIRBNB.bronze — table)"]
        B_B["bronze_bookings"]
        B_L["bronze_listings"]
        B_H["bronze_hosts"]
    end

    subgraph SILVER["Silver Layer (AIRBNB.silver — incremental)"]
        SV_B["silver_bookings"]
        SV_L["silver_listings"]
        SV_H["silver_hosts"]
    end

    subgraph MACROS["Custom Macros"]
        M_MUL["multiply(a, b)"]
        M_TAG["tag(cols)"]
        M_SCH["generate_schema_name"]
    end

    subgraph GOLD["Gold Layer (AIRBNB.gold)"]
        OBT["obt (table — metadata-driven)"]
        subgraph EPH["Ephemeral Models (CTEs)"]
            E_B["bookings"]
            E_L["listings"]
            E_H["hosts"]
        end
        subgraph SNAP["SCD Type 2 Snapshots (AIRBNB.gold)"]
            D_B["dim_bookings"]
            D_L["dim_listings"]
            D_H["dim_hosts"]
        end
        FACT["fact (table — metadata-driven)"]
    end

    S_B --> B_B
    S_L --> B_L
    S_H --> B_H
    S_B -.-> T_SRC

    B_B --> SV_B
    B_L --> SV_L
    B_H --> SV_H

    M_MUL -.-> SV_B
    M_TAG -.-> SV_L
    M_SCH -.-> BRONZE
    M_SCH -.-> SILVER
    M_SCH -.-> GOLD

    SV_B -.->|"physical table ref"| OBT
    SV_L -.->|"physical table ref"| OBT
    SV_H -.->|"physical table ref"| OBT

    OBT --> E_B --> D_B
    OBT --> E_L --> D_L
    OBT --> E_H --> D_H

    OBT -.->|"physical table ref"| FACT
    D_B -.->|"physical table ref"| FACT
    D_L -.->|"physical table ref"| FACT
    D_H -.->|"physical table ref"| FACT
```

> **Legend:** Solid arrows (`-->`) represent dbt `source()` / `ref()` lineage. Dashed arrows (`-.->`) represent macro usage, test checks, or direct Snowflake table references (see [Notes & Planned Improvements](#notes--planned-improvements)).

---

## Pipeline Execution Flow

Because `obt.sql` and `fact.sql` currently reference physical Snowflake tables rather than `ref()`, run the layers in this order on a fresh environment:

```mermaid
flowchart TD
    A["1. dbt debug (Verify Snowflake connection)"] --> B["2. dbt run -s bronze (Load raw tables)"]
    B --> C["3. dbt test (Run source_tests)"]
    C --> D["4. dbt run -s silver (Build incremental models)"]
    D --> E["5. dbt run -s obt (Build One Big Table)"]
    E --> F["6. dbt snapshot (Build SCD2 dim_bookings, dim_listings, dim_hosts)"]
    F --> G["7. dbt run -s fact (Build Gold fact table)"]
```

---

## Project Structure

```text
DBT_snowflake/
├── pyproject.toml                        # Python >=3.12 & uv dependencies (dbt-core, dbt-snowflake, sqlfmt)
├── uv.lock                               # Locked dependency versions
├── .python-version                       # Python 3.12
├── .gitignore                            # Root ignores (.venv/, logs/, *.pyc, .env)
├── README.md                             # This file
└── aws_dbt_snowflake_project/
    ├── dbt_project.yml                   # Project config, paths & schema/materialization defaults
    ├── profiles.yml                      # Local Snowflake profile (gitignored — do not commit)
    ├── .gitignore                        # Project ignores (target/, dbt_packages/, logs/, .env, profiles.yml, .user.yml)
    ├── analyses/
    │   └── explore.sql                   # Ad-hoc exploration query on bronze_bookings
    ├── macros/
    │   ├── generate_schema_name.sql      # Uses custom schema name directly without target prefix
    │   ├── multiply.sql                  # round(a * b, 2) SQL helper
    │   ├── tag.sql                       # Price tier CASE WHEN macro (low / medium / high)
    │   └── trimmer.sql                   # upper(trim(column_name)) SQL helper
    ├── models/
    │   ├── sources/
    │   │   └── sources.yml               # Declares airbnb.staging.{listings, bookings, hosts}
    │   ├── bronze/
    │   │   ├── bronze_bookings.sql       # Raw bookings copy
    │   │   ├── bronze_hosts.sql          # Raw hosts copy
    │   │   └── bronze_listings.sql       # Raw listings copy
    │   ├── silver/
    │   │   ├── silver_bookings.sql       # Incremental; calculates total_booking_amount
    │   │   ├── silver_hosts.sql          # Incremental; normalizes host_name & adds response_rate_quality
    │   │   └── silver_listings.sql       # Incremental; adds price_per_night_tag
    │   └── gold/
    │       ├── obt.sql                   # Metadata-driven One Big Table joining Silver layer
    │       ├── fact.sql                  # Metadata-driven Fact table from obt + dim snapshots
    │       └── ephemeral/
    │           ├── bookings.sql          # Ephemeral CTE selecting booking attributes from obt
    │           ├── hosts.sql             # Ephemeral CTE selecting host attributes from obt
    │           └── listings.sql          # Ephemeral CTE selecting listing attributes from obt
    ├── snapshots/
    │   ├── dim_bookings.yml              # SCD Type 2 snapshot (timestamp strategy on created_at)
    │   ├── dim_hosts.yml                 # SCD Type 2 snapshot (timestamp strategy on hosts_created_at)
    │   └── dim_listings.yml              # SCD Type 2 snapshot (timestamp strategy on listings_created_at)
    ├── tests/
    │   └── source_tests.sql              # Singular warn-level check: bookings with booking_amount < 200
    └── seeds/
        └── .gitkeep
```

---

## Data Layers & Models

### Sources (`AIRBNB.staging`)
Defined in [sources.yml](aws_dbt_snowflake_project/models/sources/sources.yml):

| Source Name | Database | Schema | Tables |
|---|---|---|---|
| `staging` | `airbnb` | `staging` | `bookings`, `listings`, `hosts` |

### Bronze Layer (`AIRBNB.bronze`)
Default config in `dbt_project.yml`: `+materialized: table`, `+schema: bronze`.

| Model | Source | Description |
|---|---|---|
| `bronze_bookings` | `source('staging', 'bookings')` | Direct copy of raw booking records |
| `bronze_hosts` | `source('staging', 'hosts')` | Direct copy of raw host records |
| `bronze_listings` | `source('staging', 'listings')` | Direct copy of raw listing records |

### Silver Layer (`AIRBNB.silver`)
Default config in `dbt_project.yml`: `+schema: silver`. Each model overrides materialization to **`incremental`**.

| Model | Unique Key | Key Transformations |
|---|---|---|
| `silver_bookings` | `booking_id` | Computes `total_booking_amount = round(nights_booked * booking_amount, 2) + cleaning_fee + service_fee` via `multiply()` macro |
| `silver_hosts` | `host_id` | Replaces spaces with `_` in `host_name`; classifies `response_rate` into `response_rate_quality` (`very good` > 95, `good` > 80, `fair` > 60, else `poor`) |
| `silver_listings` | `listing_id` | Adds `price_per_night_tag` (`low` < 100, `medium` < 200, else `high`) via `tag()` macro |

### Gold Layer (`AIRBNB.gold`)
Default config in `dbt_project.yml`: `+materialized: table`, `+schema: gold` (and `+materialized: ephemeral` under `gold/ephemeral/`).

| Model | Materialization | Description |
|---|---|---|
| `obt` | `table` | Metadata-driven Jinja loop joining `AIRBNB.silver.silver_bookings`, `silver_listings`, and `silver_hosts` into a wide One Big Table (aliases `created_at` columns as `listings_created_at` and `hosts_created_at`) |
| `bookings` | `ephemeral` | Booking attributes projected from `ref('obt')` for `dim_bookings` |
| `hosts` | `ephemeral` | Host attributes projected from `ref('obt')` for `dim_hosts` |
| `listings` | `ephemeral` | Listing attributes projected from `ref('obt')` for `dim_listings` |
| `fact` | `table` | Metadata-driven Jinja loop selecting key IDs and numeric measures (`booking_id`, `listing_id`, `host_id`, `total_booking_amount`, `accommodates`, `bedrooms`, `bathrooms`, `price_per_night`, `response_rate`) from `airbnb.gold.obt` left-joined to the three dimension snapshots |

### SCD Type 2 Snapshots (`AIRBNB.gold`)
All snapshots use `strategy: timestamp` and `dbt_valid_to_current: "to_date('9999-12-31')"` so active records hold a far-future end date instead of `NULL`.

| Snapshot | Relation | Unique Key | `updated_at` | Target |
|---|---|---|---|---|
| `dim_bookings` | `ref('bookings')` | `booking_id` | `created_at` | `airbnb.gold.dim_bookings` |
| `dim_hosts` | `ref('hosts')` | `host_id` | `hosts_created_at` | `airbnb.gold.dim_hosts` |
| `dim_listings` | `ref('listings')` | `listing_id` | `listings_created_at` | `airbnb.gold.dim_listings` |

### Data Quality Tests & Analyses

| File | Type | Severity | Purpose |
|---|---|---|---|
| `tests/source_tests.sql` | Singular test | `warn` | Flags any rows in `source('staging', 'bookings')` where `booking_amount < 200` |
| `analyses/explore.sql` | Analysis | — | Ad-hoc query: `select * from {{ ref('bronze_bookings') }} limit 10` (use `dbt show` / `dbt compile`) |

---

## Custom Macros

| Macro | File | Behavior |
|---|---|---|
| `generate_schema_name(custom_schema_name, node)` | `macros/generate_schema_name.sql` | Overrides dbt's default schema concatenation so models land directly in `bronze`, `silver`, and `gold` instead of `<target_schema>_bronze` |
| `multiply(a, b)` | `macros/multiply.sql` | Renders `round(a * b, 2)` |
| `tag(cols)` | `macros/tag.sql` | Renders a `CASE WHEN` expression categorizing values into `'low'` (`< 100`), `'medium'` (`< 200`), or `'high'` |
| `trimmer(column_name)` | `macros/trimmer.sql` | Renders `upper(trim(column_name))` *(available for reuse in models)* |

---

## Prerequisites & Stack

- **Python** `>= 3.12`
- **uv** (Python package & environment manager)
- **dbt Core** `>= 1.12.8`
- **dbt-snowflake** `>= 1.12.6`
- **sqlfmt** `>= 0.0.3`
- **Snowflake** account with database `AIRBNB` and source tables in `AIRBNB.staging` (`bookings`, `listings`, `hosts`)

---

## Setup & Installation

### 1. Create the virtual environment and install dependencies

```powershell
uv sync --link-mode=copy
```

> **Windows / OneDrive tip:** If this project lives inside a OneDrive-synced folder, `uv`'s default hardlinks can fail with `os error 396`, and OneDrive may interfere with `.venv/`. Keep the virtual environment outside OneDrive and copy files instead:
> ```powershell
> $env:UV_PROJECT_ENVIRONMENT = "C:\Users\<your-user>\.venvs\aws_dbt_snowflake"
> uv sync --link-mode=copy
> ```
> Activate it in PowerShell with:
> ```powershell
> C:\Users\<your-user>\.venvs\aws_dbt_snowflake\Scripts\Activate.ps1
> ```

### 2. Configure `profiles.yml`

Create `aws_dbt_snowflake_project/profiles.yml` (already ignored by `.gitignore`) or place it in `~/.dbt/profiles.yml`:

```yaml
aws_dbt_snowflake_project:
  target: dev
  outputs:
    dev:
      type: snowflake
      account: <orgname>-<account_name>
      user: <your_snowflake_user>
      password: <your_password>        # Or use authenticator: externalbrowser / private_key_path
      role: <your_role>
      database: AIRBNB
      warehouse: <your_warehouse>
      schema: dbt_schema
      threads: 4
```

### 3. Verify the Snowflake connection

```powershell
cd aws_dbt_snowflake_project
dbt debug
```

---

## Common dbt Commands

Run all commands from inside `aws_dbt_snowflake_project/`:

```powershell
# Verify profile and Snowflake connection
dbt debug

# Run the full pipeline layer by layer
dbt run -s bronze
dbt test
dbt run -s silver
dbt run -s obt
dbt snapshot
dbt run -s fact

# Run a single model or folder
dbt run -s silver_bookings
dbt run -s silver
dbt run -s models/silver/silver_listings.sql

# Preview a model or analysis without creating a table
dbt show -s silver_bookings --limit 5
dbt show -s explore --limit 10

# Compile SQL only (outputs to target/compiled/)
dbt compile -s explore

# Force a full re-parse if stale artifacts cause errors
dbt snapshot --no-partial-parse
```

---

## Notes & Planned Improvements

- **Use `ref()` in `obt.sql` and `fact.sql`:** Both models currently reference hardcoded Snowflake table names (e.g., `AIRBNB.silver.silver_bookings`, `airbnb.gold.dim_bookings`). Switching to `{{ ref('...') }}` will register full lineage in dbt's DAG and allow a single `dbt build` to run in dependency order.
- **Filter SCD Type 2 snapshots in `fact.sql`:** Once snapshots accumulate historical rows, `LEFT JOIN`s to `dim_bookings`, `dim_listings`, and `dim_hosts` should filter to current rows (`dbt_valid_to = to_date('9999-12-31')`) to avoid duplicating fact records.
- **Deduplicate dimension CTEs:** `models/gold/ephemeral/hosts.sql` and `listings.sql` select from `obt` (booking grain). Adding `DISTINCT` or row-number deduplication on `host_id` / `listing_id` prevents duplicate-key errors in timestamp snapshots.
- **Add incremental filters (`{% if is_incremental() %}`):** The silver models declare `materialized = 'incremental'` and `unique_key`, so adding `where created_at > (select max(created_at) from {{ this }})` will enable true incremental loads instead of merging all source rows each run.
- **`secure-local-storage` install warning:** With `dbt-snowflake==1.12.6` and `snowflake-connector-python>=5.0`, `uv` may print a harmless warning that the `secure-local-storage` extra does not exist (it was removed in connector v5.0 because token caching is now built in).
- **Security:** `profiles.yml` and `.user.yml` are gitignored so credentials are never committed to version control.
=======
# airbnb-dbt-snowflake
End-to-end Airbnb ELT pipeline using dbt Core and Snowflake with a Medallion architecture (Bronze, Silver, Gold), incremental models, SCD Type 2 snapshots, and reusable Jinja macros.
>>>>>>> c5d862065021344bbd413725bc6f3f0e10f6f686
