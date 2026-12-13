/*
===============================================================================
Quality Checks: Silver Layer (MySQL 8)
===============================================================================
Purpose:
    Run after CALL silver.load_silver(); to prove the silver layer is clean.
    Most checks have the expectation "no results": any row returned is a
    problem to investigate.

    Checks:
      1. Reconciliation: every bronze row is either in silver or rejected
      2. Primary keys: no NULLs, no duplicates
      3. Unwanted spaces
      4. Standardized values (low-cardinality columns)
      5. Dates: valid ranges and order
      6. Business rule: sales = quantity x price, all positive
      7. Joins between tables (referential integrity)
      8. Rejected records and the audit log

    Plain SELECT queries only, so it runs fine in Beekeeper Studio.
===============================================================================
*/

-- =============================================================================
-- 1. Reconciliation (latest silver run)
--    Expectation: difference = 0 on every row
-- =============================================================================
SELECT
    l.table_name,
    b.bronze_rows,
    l.rows_loaded   AS silver_rows,
    l.rows_rejected AS rejected_rows,
    b.bronze_rows - l.rows_loaded - l.rows_rejected AS difference
FROM dw_audit.load_log l
JOIN (
    SELECT 'crm_cust_info' AS table_name, COUNT(*) AS bronze_rows FROM bronze.crm_cust_info
    UNION ALL SELECT 'crm_prd_info',      COUNT(*) FROM bronze.crm_prd_info
    UNION ALL SELECT 'crm_sales_details', COUNT(*) FROM bronze.crm_sales_details
    UNION ALL SELECT 'erp_cust_az12',     COUNT(*) FROM bronze.erp_cust_az12
    UNION ALL SELECT 'erp_loc_a101',      COUNT(*) FROM bronze.erp_loc_a101
    UNION ALL SELECT 'erp_px_cat_g1v2',   COUNT(*) FROM bronze.erp_px_cat_g1v2
) b ON b.table_name = l.table_name
WHERE l.batch_id = (SELECT batch_id FROM dw_audit.load_log
                    WHERE layer = 'silver' ORDER BY log_id DESC LIMIT 1)
ORDER BY l.log_id;

-- =============================================================================
-- 2. Primary keys: NULLs or duplicates
--    Expectation: no results
-- =============================================================================
SELECT cst_id, COUNT(*) AS times
FROM silver.crm_cust_info
GROUP BY cst_id
HAVING COUNT(*) > 1 OR cst_id IS NULL;

SELECT prd_id, COUNT(*) AS times
FROM silver.crm_prd_info
GROUP BY prd_id
HAVING COUNT(*) > 1 OR prd_id IS NULL;

-- =============================================================================
-- 3. Unwanted spaces
--    Expectation: no results
-- =============================================================================
SELECT cst_key, cst_firstname, cst_lastname
FROM silver.crm_cust_info
WHERE cst_key != TRIM(cst_key)
   OR cst_firstname != TRIM(cst_firstname)
   OR cst_lastname != TRIM(cst_lastname);

SELECT prd_nm FROM silver.crm_prd_info WHERE prd_nm != TRIM(prd_nm);

SELECT * FROM silver.erp_px_cat_g1v2
WHERE cat != TRIM(cat) OR subcat != TRIM(subcat) OR maintenance != TRIM(maintenance);

-- =============================================================================
-- 4. Standardized values
--    Expectation: only full, friendly words and 'n/a', no codes, no NULLs
-- =============================================================================
SELECT 'cst_marital_status' AS column_name, cst_marital_status AS value, COUNT(*) AS n_rows
FROM silver.crm_cust_info GROUP BY cst_marital_status
UNION ALL
SELECT 'cst_gndr', cst_gndr, COUNT(*) FROM silver.crm_cust_info GROUP BY cst_gndr
UNION ALL
SELECT 'prd_line', prd_line, COUNT(*) FROM silver.crm_prd_info GROUP BY prd_line
UNION ALL
SELECT 'gen', gen, COUNT(*) FROM silver.erp_cust_az12 GROUP BY gen
UNION ALL
SELECT 'cntry', cntry, COUNT(*) FROM silver.erp_loc_a101 GROUP BY cntry
UNION ALL
SELECT 'maintenance', maintenance, COUNT(*) FROM silver.erp_px_cat_g1v2 GROUP BY maintenance
ORDER BY column_name, value;

-- Cost: no NULLs or negatives. Expectation: no results
SELECT prd_id, prd_cost FROM silver.crm_prd_info WHERE prd_cost < 0 OR prd_cost IS NULL;

-- =============================================================================
-- 5. Dates
-- =============================================================================
-- Product history: end date before start date. Expectation: no results
SELECT * FROM silver.crm_prd_info WHERE prd_end_dt < prd_start_dt;

-- Product history: overlapping periods for the same product
-- (each end date must be before the next start date). Expectation: no results
SELECT *
FROM (
    SELECT prd_key, prd_start_dt, prd_end_dt,
           LEAD(prd_start_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt) AS next_start
    FROM silver.crm_prd_info
) t
WHERE prd_end_dt >= next_start;

-- Sales: order after shipping or due date. Expectation: no results
SELECT * FROM silver.crm_sales_details
WHERE sls_order_dt > sls_ship_dt OR sls_order_dt > sls_due_dt;

-- Sales: how many order dates were unusable in the source (now NULL).
-- Expectation: a small, known number (19 in the original data)
SELECT COUNT(*) AS order_dates_set_to_null
FROM silver.crm_sales_details WHERE sls_order_dt IS NULL;

-- Birth dates: in the future or older than 100 years.
-- Expectation: no future dates. Very old ones (before 1924) are kept but
-- flagged here for the business to confirm.
SELECT
    SUM(bdate > CURDATE())       AS future_birthdates,
    SUM(bdate < '1924-01-01')    AS born_before_1924
FROM silver.erp_cust_az12;

-- =============================================================================
-- 6. Business rule: sales = quantity x price, all values positive
--    Expectation: no results
-- =============================================================================
SELECT DISTINCT sls_sales, sls_quantity, sls_price
FROM silver.crm_sales_details
WHERE sls_sales != sls_quantity * sls_price
   OR sls_sales IS NULL OR sls_quantity IS NULL OR sls_price IS NULL
   OR sls_sales <= 0 OR sls_quantity <= 0 OR sls_price <= 0
ORDER BY sls_sales, sls_quantity, sls_price;

-- =============================================================================
-- 7. Joins between tables (referential integrity)
--    Expectation: 0 on every row, except products -> categories (see note)
-- =============================================================================
SELECT 'sales -> products (sls_prd_key = prd_key)' AS check_name,
       COUNT(*) AS unmatched_rows
FROM silver.crm_sales_details
WHERE sls_prd_key NOT IN (SELECT prd_key FROM silver.crm_prd_info)
UNION ALL
SELECT 'sales -> customers (sls_cust_id = cst_id)', COUNT(*)
FROM silver.crm_sales_details
WHERE sls_cust_id NOT IN (SELECT cst_id FROM silver.crm_cust_info)
UNION ALL
SELECT 'erp customers -> crm customers (cid = cst_key)', COUNT(*)
FROM silver.erp_cust_az12
WHERE cid NOT IN (SELECT cst_key FROM silver.crm_cust_info)
UNION ALL
SELECT 'erp locations -> crm customers (cid = cst_key)', COUNT(*)
FROM silver.erp_loc_a101
WHERE cid NOT IN (SELECT cst_key FROM silver.crm_cust_info)
UNION ALL
-- Note: 7 products belong to category CO_PE, which does not exist in the
-- ERP category table. Expected: 7. It is a source gap, not a cleaning error.
SELECT 'products -> categories (cat_id = id)', COUNT(*)
FROM silver.crm_prd_info
WHERE cat_id NOT IN (SELECT id FROM silver.erp_px_cat_g1v2);

-- =============================================================================
-- 8. Rejected records and the audit log
-- =============================================================================
-- What was rejected in the latest silver run, and why
SELECT table_name, reason, COUNT(*) AS n_rows
FROM dw_audit.rejected_records
WHERE batch_id = (SELECT batch_id FROM dw_audit.load_log
                  WHERE layer = 'silver' ORDER BY log_id DESC LIMIT 1)
GROUP BY table_name, reason;

-- The rejected rows themselves, with the original data
SELECT record_key, reason, record_data
FROM dw_audit.rejected_records
WHERE batch_id = (SELECT batch_id FROM dw_audit.load_log
                  WHERE layer = 'silver' ORDER BY log_id DESC LIMIT 1)
ORDER BY reason, record_key;

-- Problem loads in any layer. Expectation: no results
SELECT * FROM dw_audit.load_log WHERE status IN ('RUNNING', 'EMPTY', 'FAILED');
