/*
===============================================================================
Data Profiling: Find Quality Issues in Bronze (MySQL 8)
===============================================================================
Purpose:
    The "explore and check" step from the video, done BEFORE writing any
    silver transformation: you cannot fix issues you have not found.
    Each query counts one kind of issue in the bronze layer.

    The "found" numbers in the comments are what the original course data
    gives. They explain every transformation in proc_load_silver.sql.

    Plain SELECT queries only, so it runs fine in Beekeeper Studio.
    Tip: always LIMIT queries that return rows; never scan millions of
    rows just to look at the data.
===============================================================================
*/

-- =============================================================================
-- crm_cust_info
-- =============================================================================
-- Duplicated or NULL primary keys. Found: 5 duplicated IDs + NULL group
SELECT cst_id, COUNT(*) AS times
FROM bronze.crm_cust_info
GROUP BY cst_id
HAVING COUNT(*) > 1 OR cst_id IS NULL;

-- Look at one duplicated customer: the newest row has the freshest data
SELECT * FROM bronze.crm_cust_info WHERE cst_id = 29466 ORDER BY cst_create_date DESC;

-- Unwanted spaces. Found: 17 first names, 22 last names
SELECT
    SUM(cst_firstname != TRIM(cst_firstname)) AS firstnames_with_spaces,
    SUM(cst_lastname  != TRIM(cst_lastname))  AS lastnames_with_spaces,
    SUM(cst_gndr      != TRIM(cst_gndr))      AS genders_with_spaces
FROM bronze.crm_cust_info;

-- Low-cardinality values. Found: codes (S, M, F) and NULLs
SELECT cst_marital_status, COUNT(*) FROM bronze.crm_cust_info GROUP BY cst_marital_status;
SELECT cst_gndr, COUNT(*)           FROM bronze.crm_cust_info GROUP BY cst_gndr;

-- =============================================================================
-- crm_prd_info
-- =============================================================================
-- Primary key. Found: no issues
SELECT prd_id, COUNT(*) FROM bronze.crm_prd_info
GROUP BY prd_id HAVING COUNT(*) > 1 OR prd_id IS NULL;

-- Category ID hidden in prd_key: does it match the ERP category table?
-- Found: 1 category (CO_PE, used by 7 products) with no match in the ERP table
SELECT DISTINCT REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_') AS cat_id
FROM bronze.crm_prd_info
WHERE REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_')
      NOT IN (SELECT id FROM bronze.erp_px_cat_g1v2);

-- Product key after the category part: does it match the sales table?
-- Found: 220 product rows with no sales (products never sold, which is fine)
SELECT COUNT(*) AS products_never_sold
FROM bronze.crm_prd_info
WHERE SUBSTRING(prd_key, 7) NOT IN (SELECT sls_prd_key FROM bronze.crm_sales_details);

-- Cost: NULL or negative. Found: 2 NULL, 0 negative
SELECT SUM(prd_cost IS NULL) AS null_costs, SUM(prd_cost < 0) AS negative_costs
FROM bronze.crm_prd_info;

-- Product line codes. Found: M, R, S, T (with a trailing space) and NULL
SELECT prd_line, COUNT(*) FROM bronze.crm_prd_info GROUP BY prd_line;

-- End date before start date. Found: 200 rows
SELECT COUNT(*) AS end_before_start FROM bronze.crm_prd_info WHERE prd_end_dt < prd_start_dt;

-- Look at one product's history to see the problem
SELECT prd_id, prd_key, prd_cost, prd_start_dt, prd_end_dt
FROM bronze.crm_prd_info
WHERE prd_key IN ('AC-HE-HL-U509-R', 'AC-HE-HL-U509')
ORDER BY prd_key, prd_start_dt;

-- =============================================================================
-- crm_sales_details
-- =============================================================================
-- Unwanted spaces in the order number. Found: none
SELECT COUNT(*) FROM bronze.crm_sales_details WHERE sls_ord_num != TRIM(sls_ord_num);

-- Order date numbers that cannot be dates.
-- Found: 17 zeros, 2 with the wrong number of digits
SELECT
    SUM(sls_order_dt = 0)                                 AS zero_dates,
    SUM(sls_order_dt != 0 AND CHAR_LENGTH(sls_order_dt) != 8) AS wrong_length,
    SUM(sls_order_dt > 20500101 OR (sls_order_dt != 0 AND sls_order_dt < 19000101)) AS out_of_range
FROM bronze.crm_sales_details;

-- 8-digit values that are still not real dates (like 20101332).
-- These would make the silver load fail. Found: 0
SELECT COUNT(*) AS invalid_8_digit_dates
FROM bronze.crm_sales_details
WHERE CHAR_LENGTH(sls_order_dt) = 8 AND STR_TO_DATE(sls_order_dt, '%Y%m%d') IS NULL;

-- Same checks for ship and due dates. Found: none
SELECT
    SUM(sls_ship_dt = 0 OR CHAR_LENGTH(sls_ship_dt) != 8) AS bad_ship_dates,
    SUM(sls_due_dt  = 0 OR CHAR_LENGTH(sls_due_dt)  != 8) AS bad_due_dates
FROM bronze.crm_sales_details;

-- Order date after shipping or due date. Found: none
SELECT COUNT(*) FROM bronze.crm_sales_details
WHERE sls_order_dt > sls_ship_dt OR sls_order_dt > sls_due_dt;

-- Business rule: sales = quantity x price, all positive.
-- Found: 35 rows break it (NULLs, zeros, negatives, wrong totals)
SELECT DISTINCT sls_sales, sls_quantity, sls_price
FROM bronze.crm_sales_details
WHERE sls_sales != sls_quantity * sls_price
   OR sls_sales IS NULL OR sls_quantity IS NULL OR sls_price IS NULL
   OR sls_sales <= 0 OR sls_quantity <= 0 OR sls_price <= 0
ORDER BY sls_sales, sls_quantity, sls_price;

-- =============================================================================
-- erp_cust_az12
-- =============================================================================
-- Customer IDs with an extra 'NAS' prefix. Found: 11,042
SELECT COUNT(*) AS ids_with_nas_prefix FROM bronze.erp_cust_az12 WHERE cid LIKE 'NAS%';

-- Birth dates out of range. Found: 15 before 1924, 16 in the future
SELECT
    SUM(bdate < '1924-01-01') AS born_before_1924,
    SUM(bdate > CURDATE())    AS born_in_future
FROM bronze.erp_cust_az12;

-- Gender values. Found: Male, Female, M, F, blanks, NULL
SELECT CONCAT('[', IFNULL(gen, 'NULL'), ']') AS gen, COUNT(*)
FROM bronze.erp_cust_az12 GROUP BY gen;

-- =============================================================================
-- erp_loc_a101
-- =============================================================================
-- Customer IDs with a '-' (CRM keys have none). Found: all 18,484
SELECT COUNT(*) AS ids_with_dash FROM bronze.erp_loc_a101 WHERE cid LIKE '%-%';

-- Country values. Found: DE, US, USA, blanks and NULL mixed with full names
SELECT CONCAT('[', IFNULL(cntry, 'NULL'), ']') AS cntry, COUNT(*)
FROM bronze.erp_loc_a101 GROUP BY cntry ORDER BY cntry;

-- =============================================================================
-- erp_px_cat_g1v2
-- =============================================================================
-- Unwanted spaces. Found: none
SELECT * FROM bronze.erp_px_cat_g1v2
WHERE cat != TRIM(cat) OR subcat != TRIM(subcat) OR maintenance != TRIM(maintenance);

-- Values. Found: clean (4 categories; maintenance only Yes / No)
SELECT DISTINCT cat FROM bronze.erp_px_cat_g1v2;
SELECT DISTINCT maintenance FROM bronze.erp_px_cat_g1v2;
