# Part 2: Building the Silver Layer (MySQL version)

The silver layer is a **clean, standardized copy of bronze**. Every table from bronze gets a silver twin with the same structure (plus a few changes), and the data is fixed on the way: duplicates removed, codes turned into words, wrong values corrected or rejected. It is still a **full load** (TRUNCATE, then INSERT), and there is **no new data model** yet. Joining everything into business objects happens in the gold layer.

## 1. The process

```mermaid
flowchart LR
    A[Explore and<br/>understand the data] --> B[Check quality issues<br/>in bronze]
    B --> C[Write transformations<br/>to fix them]
    C --> D[Insert into silver]
    D --> E{Validate silver:<br/>any issues left?}
    E -- yes --> B
    E -- no --> F[Document<br/>data flow + integration]
    F --> G[Commit to Git]
```

Never transform before you know what is wrong. First find the issues, then fix them, then check silver again. Coding and validating go round in a cycle until the checks are clean.

## 2. Exploring the sources

Bronze focused only on getting data in. Silver starts by understanding what is inside each table and how the tables connect.

| Table | What it holds | Keys |
| --- | --- | --- |
| `crm_cust_info` | Customer details: name, marital status, gender, creation date | `cst_id` (technical ID), `cst_key` (customer number) |
| `crm_prd_info` | Products, **current and history**: the same product appears once per cost period, with start and end dates | `prd_id`, `prd_key` (product number, with the category hidden in the first 5 characters) |
| `crm_sales_details` | Transactions: orders, dates, sales, quantity, price | links to products by `sls_prd_key`, to customers by `sls_cust_id` |
| `erp_cust_az12` | Extra customer data: birth date, gender | `cid` = customer number (`cst_key`) |
| `erp_loc_a101` | Customer location: country | `cid` = customer number (`cst_key`) |
| `erp_px_cat_g1v2` | Product categories and subcategories, maintenance flag | `id` = category ID |

Tip: always limit exploration queries (`LIMIT 1000`). Never scan millions of rows just to look at the data.

## 3. Data integration model

How the six tables join together. This was drawn while exploring, so you remember the relationships later.

```mermaid
flowchart LR
    subgraph CRM
        S[crm_sales_details<br/>transactions]
        P[crm_prd_info<br/>products + history]
        C[crm_cust_info<br/>customers]
    end
    subgraph ERP
        X[erp_px_cat_g1v2<br/>product categories]
        Z[erp_cust_az12<br/>birth date, gender]
        L[erp_loc_a101<br/>country]
    end
    S -- "sls_prd_key = prd_key" --> P
    S -- "sls_cust_id = cst_id" --> C
    P -- "cat_id = id" --> X
    Z -- "cid = cst_key" --> C
    L -- "cid = cst_key" --> C
```

Two important findings:
- The CRM and ERP systems join customers through the **customer number** (`cst_key`), not the technical ID.
- Products join to categories through the **first 5 characters of `prd_key`**, which is why silver derives a new `cat_id` column.

## 4. Silver layer rules

| Rule | Value |
| --- | --- |
| Load type | Full load: TRUNCATE, then INSERT ... SELECT from bronze |
| Transformations | Many: cleansing, standardization, derived columns, enrichment |
| Data model | None (that is gold) |
| Table structure | Same as bronze, plus metadata columns and a few fixes |

**Metadata columns** are extra columns the data engineers add; they do not come from the source. Silver adds `dwh_create_date` to every table (filled automatically with `DEFAULT CURRENT_TIMESTAMP`), so you always know when a row was loaded. The `dwh_` prefix marks columns that belong to the warehouse. Other common ones: update date, source system, source file name. They are like labels on everything: very useful when you investigate a data issue.

**DDL changes compared to bronze:**

| Table | Change | Why |
| --- | --- | --- |
| All | `dwh_create_date DATETIME DEFAULT CURRENT_TIMESTAMP` | Metadata: load time |
| `crm_prd_info` | New column `cat_id` | Derived from `prd_key` to join categories |
| `crm_prd_info` | `prd_start_dt`, `prd_end_dt` are DATE, not DATETIME | The source never has a time part |
| `crm_sales_details` | Order, ship and due dates are DATE, not INT | `20101229` becomes a real date |

## 5. Issues found and how they were fixed

Numbers come from `scripts/silver/profile_bronze.sql` run on the real data.

| Table | Issue found | Fix | Type of transformation |
| --- | --- | --- | --- |
| crm_cust_info | 5 customer IDs appear more than once (6 extra rows) | Keep only the newest row per ID (ROW_NUMBER by create date) | Remove duplicates, filtering |
| crm_cust_info | 4 rows with no `cst_id` | Rejected (no key, cannot be joined) | Filtering |
| crm_cust_info | 17 first names and 22 last names with extra spaces | `TRIM` | Remove unwanted spaces |
| crm_cust_info | Codes `S`, `M`, `F` and NULLs | `Single`, `Married`, `Female`, `Male`, `n/a` | Standardization, missing data |
| crm_prd_info | Category hidden inside `prd_key` | New `cat_id`, and `prd_key` keeps only the product part | Derived columns |
| crm_prd_info | 2 NULL costs | `IFNULL(prd_cost, 0)` | Missing data |
| crm_prd_info | Codes `M`, `R`, `S`, `T` (with spaces) and 17 NULLs | `Mountain`, `Road`, `Other Sales`, `Touring`, `n/a` | Standardization, missing data |
| crm_prd_info | 200 rows where the end date is before the start date | Rebuild end date = next start date minus 1 day (LEAD) | Enrichment, casting |
| crm_sales_details | 17 order dates are `0`, 2 have the wrong number of digits | NULL; valid ones become real dates | Invalid data, casting |
| crm_sales_details | 35 rows break the rule sales = quantity × price | Business rules below | Invalid data, derived values |
| erp_cust_az12 | 11,042 IDs start with an extra `NAS` | Remove the prefix | Invalid data |
| erp_cust_az12 | 16 birth dates in the future | NULL (15 before 1924 are kept, but flagged in checks) | Invalid data |
| erp_cust_az12 | Gender mixed: `M`, `F`, `Male`, `Female`, blanks, NULL | `Male`, `Female`, `n/a` | Standardization, missing data |
| erp_loc_a101 | All 18,484 IDs have a `-` (CRM keys do not) | `REPLACE(cid, '-', '')` | Invalid data |
| erp_loc_a101 | Countries mixed: `DE`, `US`, `USA`, blanks, NULL | `Germany`, `United States`, `n/a`, trimmed | Standardization, missing data |
| erp_px_cat_g1v2 | None | Copied as it is | (still loaded through silver) |

Project-wide standards decided along the way:
- **No abbreviations:** codes become full, friendly words.
- **No NULLs in descriptive columns:** missing values become `n/a`.
- **Defensive coding:** always `UPPER(TRIM(...))` before comparing codes, so future lowercase values or stray spaces are still caught.

## 6. Types of data transformation (vocabulary for interviews)

| Type | Meaning | Example here |
| --- | --- | --- |
| Remove duplicates | Keep one row per primary key, the most relevant one | Newest customer row by create date |
| Data filtering | Leave out rows that should not be loaded | Customers with no ID |
| Handle missing data | Replace NULL or blank with a default | `n/a`, cost `0` |
| Handle invalid values | Fix or blank out values that are wrong | Future birth dates, `0` dates, `NAS` prefix |
| Remove unwanted spaces | Trim leading and trailing spaces | Names, countries |
| Data type casting | Convert to the correct type | INT `20101229` to DATE, DATETIME to DATE |
| Normalization / standardization | Map codes to consistent, friendly values | `M` to `Male`, `DE` to `Germany` |
| Derived columns | Create a new column from existing ones | `cat_id` from `prd_key` |
| Data enrichment | Add new, valuable information | Rebuilt product end dates |

Not done in silver (they belong to gold): business logic, aggregations, data integration into business objects.

## 7. Deep dives

### 7.1 Removing duplicates with ROW_NUMBER

```sql
ROW_NUMBER() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC) AS flag_last
-- keep WHERE flag_last = 1
```
`PARTITION BY` restarts the numbering for each customer; `ORDER BY ... DESC` gives number 1 to the newest row.

| Layer | cst_id | first name | last name | marital status | created |
| --- | --- | --- | --- | --- | --- |
| bronze | 29466 | NULL | NULL | NULL | 2026-01-25 |
| bronze | 29466 | Lance | Jimenez | M | 2026-01-26 |
| bronze | 29466 | Lance | Jimenez | M | 2026-01-27 |
| **silver** | 29466 | Lance | Jimenez | **Married** | 2026-01-27 |

### 7.2 Rebuilding product end dates with LEAD

The source end dates made no sense (end before start). Swapping them does not work either, because the periods would then overlap (one year would have two prices). The fix: **ignore the source end date and rebuild it from the next start date**.

```mermaid
flowchart LR
    A["Period 1<br/>start 2011-07-01<br/>cost 12"] -->|"next start 2012-07-01<br/>minus 1 day"| A2["end 2012-06-30"]
    B["Period 2<br/>start 2012-07-01<br/>cost 14"] -->|"next start 2013-07-01<br/>minus 1 day"| B2["end 2013-06-30"]
    C["Period 3 (current)<br/>start 2013-07-01<br/>cost 13"] -->|"no next period"| C2["end NULL"]
```

```sql
DATE_SUB(LEAD(prd_start_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt), INTERVAL 1 DAY)
```
`LEAD` reads a value from the **next** row in the window (`LAG` reads the previous one).

| Layer | prd_id | cost | start | end |
| --- | --- | --- | --- | --- |
| bronze | 212 | 12 | 2011-07-01 | 2007-12-28 |
| bronze | 213 | 14 | 2012-07-01 | 2008-12-27 |
| bronze | 214 | 13 | 2013-07-01 | NULL |
| **silver** | 212 | 12 | 2011-07-01 | **2012-06-30** |
| **silver** | 213 | 14 | 2012-07-01 | **2013-06-30** |
| **silver** | 214 | 13 | 2013-07-01 | NULL (current price) |

Rules for history tables: each period has a start; end is after start; the end of one period is before the start of the next; only the current period may have no end.

For a complex fix like this: try it on 2 or 3 examples first (in Excel or on paper), agree on it with the source experts, then build the logic on a small filter, then apply it to the whole query.

### 7.3 Sales and price business rules

Rule: **sales = quantity × price**, and all three must be positive (not NULL, not 0, not negative). Quantity was always fine; sales and price were not. Data issues like this are discussed with the business or source experts; they decide the rules:

| Situation | Rule |
| --- | --- |
| Sales is NULL, 0, negative, or not equal to quantity × price | Recalculate: sales = quantity × ABS(price) |
| Price is NULL or 0 | Derive: price = sales ÷ quantity (NULLIF protects against dividing by 0) |
| Price is negative | Make it positive (ABS) |

| Order | old sales | qty | old price | new sales | new price | What happened |
| --- | --- | --- | --- | --- | --- | --- |
| SO58818 | 21 | 1 | -21 | 21 | 21 | Negative price made positive |
| SO51259 | 10 | 2 | NULL | 10 | 5 | Price derived from sales ÷ quantity |
| SO61548 | NULL | 1 | 9 | 9 | 9 | Missing sales recalculated |
| SO69215 | -35 | 1 | 35 | 35 | 35 | Negative sales recalculated |
| SO58335 | 35 | 2 | 35 | 70 | 35 | Wrong total recalculated |

**Note on one difference from the original repo's code:** the video states the rule "a negative price becomes positive". The repo's SQL Server code instead derives every price that is 0 or less from sales ÷ quantity. This version follows the stated rule, which also keeps sales and price consistent with each other. On this data both give the same result, and the silver checks find 0 rows breaking the rule.

### 7.4 Turning number dates into real dates

```sql
CASE
    WHEN sls_order_dt = 0 OR CHAR_LENGTH(sls_order_dt) != 8 THEN NULL
    ELSE STR_TO_DATE(sls_order_dt, '%Y%m%d')
END
```
`20101229` has the year, then month, then day, so a valid one always has 8 digits. Values like `0`, `5489` or `32154` cannot be dates and become NULL. The same rule is applied to ship and due dates even though they had no issues today: defensive coding for future data.

One catch: in MySQL's strict mode, an 8-digit value that is still not a real date (like `20101332`) makes the whole INSERT fail. `profile_bronze.sql` checks for this (0 found). If it ever happens, the procedure fails, logs the error, and you add a fix.

## 8. Rejected records (added beyond the video)

The video simply filters out bad customer rows. Here they are **kept, with the reason**, in `dw_audit.rejected_records`:

| Column | Meaning |
| --- | --- |
| batch_id | Which run rejected it (links to `load_log`) |
| table_name | Which silver table it was meant for |
| record_key | Its key, to find it quickly |
| reason | Why it was left out |
| record_data | The **full original row as JSON** (`JSON_OBJECT`) |

This gives an exact reconciliation for every table:

**bronze rows = silver rows + rejected rows**

| Table | Bronze | Silver | Rejected | Difference |
| --- | --- | --- | --- | --- |
| crm_cust_info | 18,494 | 18,484 | 10 (4 no ID + 6 older duplicates) | 0 |
| all other tables | same as silver | | 0 | 0 |

Design choice: a row is **rejected only when it cannot be fixed** (no key, or a duplicate). Everything else is fixed and kept, because losing a sale is worse than correcting a typo.

## 9. Error handling: MySQL's TRY / CATCH

```sql
DECLARE EXIT HANDLER FOR SQLEXCEPTION
BEGIN
    GET DIAGNOSTICS CONDITION 1 @err_no = MYSQL_ERRNO, @err_msg = MESSAGE_TEXT;
    CALL dw_audit.fail_load(v_log_id, CONCAT('Error ', @err_no, ': ', @err_msg));
    RESIGNAL;
END;
```

| SQL Server | MySQL | Meaning |
| --- | --- | --- |
| `BEGIN TRY ... END TRY` | (the procedure body) | The code that might fail |
| `BEGIN CATCH ... END CATCH` | `DECLARE EXIT HANDLER FOR SQLEXCEPTION` | What to do when an error happens |
| `ERROR_NUMBER()`, `ERROR_MESSAGE()` | `GET DIAGNOSTICS ... MYSQL_ERRNO, MESSAGE_TEXT` | Read the error details |
| `PRINT` the error | `fail_load`: status `FAILED` + `error_message` in the log | Record it |
| (error swallowed) | `RESIGNAL` | Pass the error on so the caller (or a scheduler) also sees it |

Tested: hiding one bronze table made that load show `FAILED` with `Error 1146: Table 'bronze.erp_loc_a101' doesn't exist`, while the earlier tables showed `SUCCESS`. So you know exactly where a run broke.

## 10. SQL Server (video) vs MySQL (this project)

| SQL Server | MySQL | Note |
| --- | --- | --- |
| `CREATE OR ALTER PROCEDURE` | `DROP PROCEDURE IF EXISTS` + `CREATE PROCEDURE` | |
| `EXEC silver.load_silver` | `CALL silver.load_silver();` | |
| `DATETIME2 DEFAULT GETDATE()` | `DATETIME DEFAULT CURRENT_TIMESTAMP` | Metadata column |
| `ISNULL(x, 0)` | `IFNULL(x, 0)` or `COALESCE(x, 0)` | |
| `LEN(x)` | `CHAR_LENGTH(x)` | |
| `SUBSTRING(x, 7, LEN(x))` | `SUBSTRING(x, 7)` | No length = rest of the text |
| `GETDATE()` | `CURDATE()` / `NOW()` | |
| `CAST(CAST(int AS VARCHAR) AS DATE)` | `STR_TO_DATE(int, '%Y%m%d')` | |
| `date - 1` | `DATE_SUB(date, INTERVAL 1 DAY)` | In MySQL `date - 1` returns a **number**, not a date |
| `a / b` (integers) | `a DIV b` | MySQL `/` returns decimals |
| `PRINT` | Log table + `SELECT` summary | |
| `TRY / CATCH` | `EXIT HANDLER` + `GET DIAGNOSTICS` + `RESIGNAL` | |

## 11. Data flow diagram (lineage up to silver)

```mermaid
flowchart LR
    subgraph Sources
        CRM[(CRM)]
        ERP[(ERP)]
    end
    subgraph Bronze
        B1[crm_cust_info]
        B2[crm_prd_info]
        B3[crm_sales_details]
        B4[erp_cust_az12]
        B5[erp_loc_a101]
        B6[erp_px_cat_g1v2]
    end
    subgraph Silver
        S1[crm_cust_info]
        S2[crm_prd_info]
        S3[crm_sales_details]
        S4[erp_cust_az12]
        S5[erp_loc_a101]
        S6[erp_px_cat_g1v2]
    end
    CRM --> B1 & B2 & B3
    ERP --> B4 & B5 & B6
    B1 --> S1
    B2 --> S2
    B3 --> S3
    B4 --> S4
    B5 --> S5
    B6 --> S6
    B1 -. rejected rows .-> R[(dw_audit.<br/>rejected_records)]
```

## 12. Files and run order

| File | What it does | Run with |
| --- | --- | --- |
| `scripts/audit/ddl_audit.sql` | **Updated:** log table gets `rows_rejected` and `error_message`, new `FAILED` status, new `rejected_records` table, new `fail_load` procedure | mysql client |
| `scripts/silver/profile_bronze.sql` | Finds the issues in bronze (the exploration step) | Beekeeper |
| `scripts/silver/ddl_silver.sql` | Creates the six silver tables | mysql client |
| `scripts/silver/proc_load_silver.sql` | Creates the `silver.load_silver` procedure | mysql client |
| `scripts/silver/checks_silver.sql` | Validates silver | Beekeeper |

```text
mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/audit/ddl_audit.sql"
mysql -u root -p --local-infile=1 --table -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/bronze/load_bronze.sql"
mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/silver/ddl_silver.sql"
mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/silver/proc_load_silver.sql"
```
Then in Beekeeper: `CALL silver.load_silver();` and run `checks_silver.sql`.

The audit script recreates the log tables (it clears old log history), which is why bronze is reloaded right after it.

The whole warehouse refresh is now two steps: run the bronze load script, then `CALL silver.load_silver();`.

## 13. Validation results (checks_silver.sql)

| Check | Expectation | Result |
| --- | --- | --- |
| Reconciliation bronze = silver + rejected | difference 0 | 0 for all 6 tables |
| Primary keys NULL or duplicate | no rows | none |
| Unwanted spaces | no rows | none |
| Standardized values | only friendly words and `n/a` | as expected |
| Product end before start, overlapping periods | no rows | none |
| Order date after ship or due date | no rows | none |
| Sales = quantity × price, all positive | no rows | none |
| Sales to products, sales to customers, ERP to CRM customers | 0 unmatched | 0 |
| Products to categories | 7 (category `CO_PE` missing in ERP) | 7, a known source gap |
| Problem loads (`RUNNING`, `EMPTY`, `FAILED`) | no rows | none |

## 14. How to explain it in an interview

- "Before cleaning anything, I profiled the bronze data and found the actual issues: duplicate customer IDs, codes instead of words, product end dates before start dates, 35 sales rows breaking the sales = quantity × price rule, and IDs that didn't match between the CRM and ERP systems."
- "I removed duplicates with ROW_NUMBER, keeping the newest record, and rebuilt the product history end dates with LEAD, so each price period ends the day before the next one starts."
- "For the sales figures, I applied business rules: recalculate sales from quantity and price, derive a missing price from sales, and fix negative prices."
- "I added a rejected-records table. Rows I can't fix, like a customer with no ID, are stored with the reason and the full original row as JSON. So I can prove that bronze rows equal silver rows plus rejected rows for every table."
- "The silver load is a stored procedure with an error handler, MySQL's version of TRY/CATCH. If a step fails, the log marks that table FAILED with the exact error message, and the error is passed on to the caller."
- "After loading, a set of quality checks proves the silver layer is clean, including join checks between the two source systems."
