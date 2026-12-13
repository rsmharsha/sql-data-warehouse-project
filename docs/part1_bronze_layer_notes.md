# Part 1: Building the Bronze Layer (MySQL version)

The bronze layer is the landing zone of the data warehouse. Data is copied from the source files exactly as it arrives: no cleaning, no transformations, no data model. Every run is a **full load**: empty the table (TRUNCATE), then load the whole file again.

## 1. The process

```mermaid
flowchart LR
    A[Analyze the<br/>source systems] --> B[Code the<br/>data ingestion]
    B --> C[Validate the data<br/>completeness + schema]
    C --> D[Document<br/>data flow diagram]
    D --> E[Commit to Git]
```

Never start coding straight away. First understand the source, then build the "bridge" that brings its data into the warehouse, then check that nothing was lost or misplaced.

## 2. Analyzing a source system

Before connecting any source, interview the source system experts. Asking the right questions up front avoids wrong extraction scripts and nasty surprises later.

| Area | Questions to ask |
| --- | --- |
| Business context and ownership | What is the story behind this data? Who owns it (which IT team or department)? Which business process does it support: customer transactions, supply chain, finance reporting? |
| Documentation | Is there system documentation? A data model? A data catalog with table and column descriptions? These show how tables join together. |
| Architecture and technology | Where is the data stored: on-premises (SQL Server, Oracle) or in the cloud (Azure, AWS)? |
| Integration | How do we get the data: APIs, Kafka, file extracts, or a direct database connection? |
| Extract and load | Full load or incremental load? How much history is needed (all of it, last 10 years)? Is history kept in the source, or must the warehouse build it? |
| Size and performance | How big are the extracts: MB, GB, TB? Are there volume limits? Could our extracts slow down an old source system? |
| Security | How do we authenticate: tokens, keys, passwords? What are we authorized to access? |

If you get direct database access, you are responsible for not bringing its performance down.

## 3. Bronze layer rules

| Rule | Value |
| --- | --- |
| Load type | Full load: TRUNCATE, then insert everything |
| Transformations | None |
| Data model | None |
| Column names | One to one with the source file headers |
| Table names | `<source system>_<source table name>` |

## 4. The six bronze tables

| Bronze table | Source file | Columns |
| --- | --- | --- |
| `bronze.crm_cust_info` | source_crm/cust_info.csv | cst_id, cst_key, cst_firstname, cst_lastname, cst_marital_status, cst_gndr, cst_create_date |
| `bronze.crm_prd_info` | source_crm/prd_info.csv | prd_id, prd_key, prd_nm, prd_cost, prd_line, prd_start_dt, prd_end_dt |
| `bronze.crm_sales_details` | source_crm/sales_details.csv | sls_ord_num, sls_prd_key, sls_cust_id, sls_order_dt, sls_ship_dt, sls_due_dt, sls_sales, sls_quantity, sls_price |
| `bronze.erp_loc_a101` | source_erp/LOC_A101.csv | cid, cntry |
| `bronze.erp_cust_az12` | source_erp/CUST_AZ12.csv | cid, bdate, gen |
| `bronze.erp_px_cat_g1v2` | source_erp/PX_CAT_G1V2.csv | id, cat, subcat, maintenance |

The prefix makes it obvious which source each table came from. Note that the file names do not have the prefix, so be careful when writing the load paths.

The sales dates (`sls_order_dt` and others) arrive as numbers like `20101229`, and some are `0`. They stay `INT` in bronze and get converted to dates in the silver layer.

## 5. Data flow diagram (data lineage)

A data flow diagram shows where each table's data comes from. When something looks wrong in a report, it lets you trace the data back to its origin quickly.

```mermaid
flowchart LR
    subgraph Sources
        CRM[(CRM<br/>CSV files)]
        ERP[(ERP<br/>CSV files)]
    end
    subgraph Bronze["Bronze layer"]
        T1[crm_cust_info]
        T2[crm_prd_info]
        T3[crm_sales_details]
        T4[erp_loc_a101]
        T5[erp_cust_az12]
        T6[erp_px_cat_g1v2]
    end
    CRM --> T1
    CRM --> T2
    CRM --> T3
    ERP --> T4
    ERP --> T5
    ERP --> T6
```

## 6. SQL Server (video) vs MySQL (this project)

| Topic | SQL Server, as in the video | MySQL 8, in this project |
| --- | --- | --- |
| Layers | One `DataWarehouse` database with schemas `bronze`, `silver`, `gold` | Three databases: `bronze`, `silver`, `gold` (in MySQL a schema is a database) |
| Drop before create | `IF OBJECT_ID('bronze.x','U') IS NOT NULL DROP TABLE ...` | `DROP TABLE IF EXISTS bronze.x;` |
| Text type | `NVARCHAR(50)` | `VARCHAR(50)` with utf8mb4 |
| Load a file | `BULK INSERT ... FROM 'path'` | `LOAD DATA LOCAL INFILE 'path' INTO TABLE ...` |
| Skip the header | `FIRSTROW = 2` | `IGNORE 1 LINES` |
| Delimiter | `FIELDTERMINATOR = ','` | `FIELDS TERMINATED BY ','` |
| Empty field | Stored as NULL automatically | Stored as 0 or empty text, so we use `NULLIF(@value, '')` |
| Wrap the load | Stored procedure `bronze.load_bronze` | A script (`load_bronze.sql`), because MySQL does not allow LOAD DATA in procedures (Error 1314) |
| Messages | `PRINT` | No PRINT, so a log table: `dw_audit.load_log` |
| Error handling | `BEGIN TRY ... BEGIN CATCH` | Script stops on error and the log row stays `RUNNING` (0 rows loaded is flagged `EMPTY`) |
| Current time, duration | `GETDATE()`, `DATEDIFF(second, a, b)` | `NOW(6)`, `TIMESTAMPDIFF(MICROSECOND, a, b)` |

## 7. How the load works

For every table, `load_bronze.sql` does four steps:

```mermaid
flowchart LR
    S[start_load<br/>log row = RUNNING] --> T[TRUNCATE<br/>empty the table]
    T --> L[LOAD DATA<br/>whole file]
    L --> E[end_load<br/>SUCCESS + rows,<br/>duration, warnings]
```

**Why TRUNCATE first?** Without it, running the load twice puts every row in the table twice. Truncate and reload means each run refreshes the table from the file.

**Bulk loading** (BULK INSERT or LOAD DATA) loads the whole file in one operation instead of inserting row by row, which makes it much faster.

**Two MySQL details handled in every load:**

1. **Empty fields:** each value is read into a variable first, then saved with `NULLIF(@value, '')` so that empty becomes NULL. This matches what BULK INSERT does, and the silver layer checks (like `WHERE cst_id IS NULL`) depend on it.
2. **Windows line endings:** files saved on Windows end each line with `\r\n`. The last column would keep a hidden `\r`, so it is removed with `TRIM(TRAILING '\r' FROM ...)`.

## 8. Logging (what I added beyond the video)

The video prints messages and load durations. Since MySQL has no PRINT, every load writes a row to `dw_audit.load_log`:

| Column | Meaning |
| --- | --- |
| batch_id | Same ID for every table in one run, so you can see a whole run together |
| table_name, layer | What was loaded |
| status | `RUNNING` while loading, then `SUCCESS`, or `EMPTY` if the table has 0 rows afterwards. A row stuck on `RUNNING` means that load failed and the script stopped. `EMPTY` means the file had no data, or the load failed but the client kept going |
| start_time, end_time, duration_sec | Timing, to find slow tables (bottlenecks) |
| rows_loaded | Row count after the load, for the completeness check |
| warning_count | Values MySQL had to adjust while loading, such as a badly formatted date. More than 0 means look closer |
| rows_rejected, error_message | Added in Part 2 for the silver layer: rows deliberately left out, and the error text when a procedure marks a load `FAILED` (see part2 notes) |

This is better than printed messages because the history of every run stays queryable.

## 9. Validating the bronze layer (checks_bronze.sql)

| Check | How | What "good" looks like |
| --- | --- | --- |
| Completeness | Compare `COUNT(*)` with the file's line count | Table rows = file lines minus 1 (the header) |
| Schema | `SELECT * ... LIMIT 10` on each table | Every column has data, and the right data: no first names in the key column, no shifting |
| Hidden `\r` | Search the last text column for `CHAR(13)` | 0 rows |
| Audit log | Look for `RUNNING`, `EMPTY` or `FAILED` rows and warnings | All `SUCCESS`, warning_count 0 |

**Why columns shift:** a wrong table definition (columns in the wrong order), the wrong delimiter, or a delimiter that also appears inside a value (a comma inside a name). This is one of the most common data engineering mistakes with CSV files.

## 10. Repo structure and commit

```text
sql-data-warehouse-project/
├── datasets/
│   ├── source_crm/        cust_info.csv, prd_info.csv, sales_details.csv
│   └── source_erp/        CUST_AZ12.csv, LOC_A101.csv, PX_CAT_G1V2.csv
├── docs/                  notes and diagrams
├── scripts/
│   ├── init_database.sql
│   ├── audit/ddl_audit.sql
│   ├── bronze/            ddl_bronze.sql, load_bronze.sql, checks_bronze.sql
│   ├── silver/
│   └── gold/
└── README.md
```

Every script starts with a comment block explaining its purpose, so anyone opening the repo understands what it does.

## 11. How to run it (mysql client + Beekeeper Studio)

Two of the scripts cannot run in a GUI tool like Beekeeper Studio:

| Script needs | Why a GUI tool fails | Solution |
| --- | --- | --- |
| `DELIMITER` (to create procedures) | DELIMITER is a command of the mysql client, not of the MySQL server | Run with the mysql command-line client |
| `LOAD DATA LOCAL INFILE` | The client must agree to send a local file, and Beekeeper does not support it | Run with `mysql --local-infile=1` |

So: **run the scripts with the mysql command-line client, and explore the results in Beekeeper Studio.** This is also how a scheduled ETL job would run in real life.

One-time setup (in Beekeeper or any client, as root): `SET PERSIST local_infile = 1;`

Run order (one-shot commands, which stop at the first error):

```text
mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/init_database.sql"
mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/audit/ddl_audit.sql"
mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/bronze/ddl_bronze.sql"
mysql -u root -p --local-infile=1 --table -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/bronze/load_bronze.sql"
```

Then open `checks_bronze.sql` in Beekeeper Studio and run it there (it only has normal SELECT queries).

Do not log in to mysql and type `source ...` interactively: in that mode mysql keeps going after an error.

## 12. How to explain it in an interview

- "The bronze layer holds raw data from two sources, a CRM and an ERP, loaded from CSV files with a full load: truncate, then bulk load."
- "I built it in MySQL instead of SQL Server, so I had to adapt it. LOAD DATA is not allowed in stored procedures, so the bronze load is a script. Empty fields would become 0 instead of NULL, so I used NULLIF."
- "I added an audit log table. Every load records its row count, duration and warnings. A failed load stays as RUNNING, and a load that ends with 0 rows is flagged EMPTY, so I can see exactly which step failed."
- "The scripts run through the mysql command-line client, because GUI tools don't support DELIMITER or LOAD DATA LOCAL. That's also how a scheduled ETL job would run them."
- "After loading, I validate completeness by comparing row counts with the source files, and check the schema by sampling rows to make sure no columns shifted."
