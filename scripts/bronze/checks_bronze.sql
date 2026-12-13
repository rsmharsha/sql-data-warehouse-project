/*
===============================================================================
Quality Checks: Bronze Layer (MySQL 8)
===============================================================================
Purpose:
    Run after load_bronze.sql to validate the load, as shown in the video:
      1. Completeness: did every row from the file arrive?
      2. Schema check: is each value in the right column (no shifting)?
    Plus two MySQL-specific checks:
      3. Hidden \r characters left over from Windows line endings
      4. The audit log: any failed loads or warnings?
===============================================================================
*/

-- -----------------------------------------------------------------------------
-- 1. Completeness: row counts
--    Compare with the number of lines in each CSV file minus 1 (the header).
--    Quick way to count lines in Windows PowerShell:
--        (Get-Content .\cust_info.csv).Count
-- -----------------------------------------------------------------------------
SELECT 'crm_cust_info'     AS table_name, COUNT(*) AS row_count FROM bronze.crm_cust_info
UNION ALL
SELECT 'crm_prd_info',      COUNT(*) FROM bronze.crm_prd_info
UNION ALL
SELECT 'crm_sales_details', COUNT(*) FROM bronze.crm_sales_details
UNION ALL
SELECT 'erp_loc_a101',      COUNT(*) FROM bronze.erp_loc_a101
UNION ALL
SELECT 'erp_cust_az12',     COUNT(*) FROM bronze.erp_cust_az12
UNION ALL
SELECT 'erp_px_cat_g1v2',   COUNT(*) FROM bronze.erp_px_cat_g1v2;

-- -----------------------------------------------------------------------------
-- 2. Schema check: look at a few rows of each table.
--    Ask: is there data in every column, and is it the RIGHT data?
--    Signs of shifting: a first name inside the key column, a status
--    inside the last name column, dates inside text columns.
-- -----------------------------------------------------------------------------
SELECT * FROM bronze.crm_cust_info     LIMIT 10;
SELECT * FROM bronze.crm_prd_info      LIMIT 10;
SELECT * FROM bronze.crm_sales_details LIMIT 10;
SELECT * FROM bronze.erp_loc_a101      LIMIT 10;
SELECT * FROM bronze.erp_cust_az12     LIMIT 10;
SELECT * FROM bronze.erp_px_cat_g1v2   LIMIT 10;

-- -----------------------------------------------------------------------------
-- 3. Hidden carriage returns (\r) in the last text column of each table.
--    Expect 0 everywhere. Anything else means the line-ending fix failed.
-- -----------------------------------------------------------------------------
SELECT 'erp_loc_a101.cntry' AS column_checked, COUNT(*) AS rows_with_cr
FROM bronze.erp_loc_a101 WHERE cntry LIKE CONCAT('%', CHAR(13), '%')
UNION ALL
SELECT 'erp_cust_az12.gen', COUNT(*)
FROM bronze.erp_cust_az12 WHERE gen LIKE CONCAT('%', CHAR(13), '%')
UNION ALL
SELECT 'erp_px_cat_g1v2.maintenance', COUNT(*)
FROM bronze.erp_px_cat_g1v2 WHERE maintenance LIKE CONCAT('%', CHAR(13), '%');

-- -----------------------------------------------------------------------------
-- 4. Audit log
-- -----------------------------------------------------------------------------
-- Latest run, one row per table
SELECT table_name, status, rows_loaded, warning_count, duration_sec, start_time
FROM dw_audit.load_log
WHERE batch_id = (SELECT batch_id FROM dw_audit.load_log ORDER BY log_id DESC LIMIT 1)
ORDER BY log_id;

-- Problem loads: RUNNING = started but never finished (failed),
-- EMPTY = finished with 0 rows (empty file, or a failed load the client skipped past),
-- FAILED = a procedure caught an error (see error_message)
SELECT * FROM dw_audit.load_log WHERE status IN ('RUNNING', 'EMPTY', 'FAILED');

-- To see the warning details, run SHOW WARNINGS; straight after a single
-- LOAD DATA statement (it only shows warnings from the previous statement).
