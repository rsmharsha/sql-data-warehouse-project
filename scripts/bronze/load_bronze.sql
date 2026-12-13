/*
===============================================================================
Load Script: CSV files -> Bronze Layer (MySQL 8)
===============================================================================
Purpose:
    Full load of all six bronze tables from the source CSV files.
    For each table: log the start, TRUNCATE (empty the table), load the
    file with LOAD DATA, then log the end with row count, duration and
    warnings. Run it again any time to refresh bronze from the files.

Why a script and not a stored procedure (as in the SQL Server video):
    MySQL does not allow LOAD DATA inside stored procedures
    (Error 1314: "LOAD DATA is not allowed in stored procedures").
    So the bronze load is a script. In a real setup you would schedule
    it with the mysql command-line client, for example:
        mysql --local-infile=1 -u root -p < load_bronze.sql

SQL Server to MySQL:
    BULK INSERT ... FROM 'file'   ->  LOAD DATA LOCAL INFILE 'file' INTO TABLE ...
    FIRSTROW = 2                  ->  IGNORE 1 LINES
    FIELDTERMINATOR = ','         ->  FIELDS TERMINATED BY ','
    PRINT + DATEDIFF timings      ->  dw_audit.load_log (see ddl_audit.sql)

Two MySQL details handled in every LOAD DATA below:
    1. Empty fields. BULK INSERT stores an empty field as NULL. MySQL would
       store 0 for numbers and an empty string for text, and raise warnings.
       So each value is read into a @variable first and saved with
       NULLIF(@value, ''), which turns empty into NULL.
    2. Windows line endings. If a file ends lines with \r\n, the last column
       would keep a hidden \r. TRIM(TRAILING '\r' ...) on the last column
       removes it, so the script works for both \n and \r\n files.

-------------------------------------------------------------------------------
ONE-TIME SETUP (LOAD DATA LOCAL is off by default in MySQL 8)
-------------------------------------------------------------------------------
    1. Server side, run once as root (any client, e.g. Beekeeper Studio):
           SET PERSIST local_infile = 1;
       PERSIST keeps the setting after a MySQL restart.
    2. File paths: the paths below assume the project is in
       D:/dev-sandbox/sql-data-warehouse-project. If yours is elsewhere, find and replace
       that part. Use forward slashes / even on Windows.

HOW TO RUN
    Use the mysql command-line client that comes with MySQL Server, as a
    one-shot command (Command Prompt or PowerShell):
        mysql -u root -p --local-infile=1 --table -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/bronze/load_bronze.sql"
    This mode stops at the first error, so a failed load keeps 'RUNNING'.

    Do not log in first and then type "source ..." interactively: in that
    mode mysql keeps going after an error (the log would show 'EMPTY').
    GUI tools like Beekeeper Studio cannot run LOAD DATA LOCAL at all.
    (MySQL Workbench can, after adding OPT_LOCAL_INFILE=1 in the
    connection's Advanced settings.)

Errors you may see:
    3948: Loading local data is disabled      -> step 1 missing, or no --local-infile=1
    2068: LOAD DATA LOCAL INFILE file request rejected  -> no --local-infile=1
    2  : File not found                       -> wrong path in step 2
===============================================================================
*/

SET @batch_id    = UUID();
SET @batch_start = NOW(6);

-- =============================================================================
-- Source system: CRM
-- =============================================================================

-- crm_cust_info ---------------------------------------------------------------
CALL dw_audit.start_load(@batch_id, 'bronze', 'crm_cust_info', @log_id);

TRUNCATE TABLE bronze.crm_cust_info;

LOAD DATA LOCAL INFILE 'D:/dev-sandbox/sql-data-warehouse-project/datasets/source_crm/cust_info.csv'
INTO TABLE bronze.crm_cust_info
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(@cst_id, @cst_key, @cst_firstname, @cst_lastname, @cst_marital_status, @cst_gndr, @cst_create_date)
SET
    cst_id             = NULLIF(@cst_id, ''),
    cst_key            = NULLIF(@cst_key, ''),
    cst_firstname      = NULLIF(@cst_firstname, ''),
    cst_lastname       = NULLIF(@cst_lastname, ''),
    cst_marital_status = NULLIF(@cst_marital_status, ''),
    cst_gndr           = NULLIF(@cst_gndr, ''),
    cst_create_date    = NULLIF(TRIM(TRAILING '\r' FROM @cst_create_date), '');

SET @load_warnings = @@warning_count;
CALL dw_audit.end_load(@log_id, @load_warnings);

-- crm_prd_info ----------------------------------------------------------------
CALL dw_audit.start_load(@batch_id, 'bronze', 'crm_prd_info', @log_id);

TRUNCATE TABLE bronze.crm_prd_info;

LOAD DATA LOCAL INFILE 'D:/dev-sandbox/sql-data-warehouse-project/datasets/source_crm/prd_info.csv'
INTO TABLE bronze.crm_prd_info
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(@prd_id, @prd_key, @prd_nm, @prd_cost, @prd_line, @prd_start_dt, @prd_end_dt)
SET
    prd_id       = NULLIF(@prd_id, ''),
    prd_key      = NULLIF(@prd_key, ''),
    prd_nm       = NULLIF(@prd_nm, ''),
    prd_cost     = NULLIF(@prd_cost, ''),
    prd_line     = NULLIF(@prd_line, ''),
    prd_start_dt = NULLIF(@prd_start_dt, ''),
    prd_end_dt   = NULLIF(TRIM(TRAILING '\r' FROM @prd_end_dt), '');

SET @load_warnings = @@warning_count;
CALL dw_audit.end_load(@log_id, @load_warnings);

-- crm_sales_details -----------------------------------------------------------
CALL dw_audit.start_load(@batch_id, 'bronze', 'crm_sales_details', @log_id);

TRUNCATE TABLE bronze.crm_sales_details;

LOAD DATA LOCAL INFILE 'D:/dev-sandbox/sql-data-warehouse-project/datasets/source_crm/sales_details.csv'
INTO TABLE bronze.crm_sales_details
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(@sls_ord_num, @sls_prd_key, @sls_cust_id, @sls_order_dt, @sls_ship_dt, @sls_due_dt,
 @sls_sales, @sls_quantity, @sls_price)
SET
    sls_ord_num  = NULLIF(@sls_ord_num, ''),
    sls_prd_key  = NULLIF(@sls_prd_key, ''),
    sls_cust_id  = NULLIF(@sls_cust_id, ''),
    sls_order_dt = NULLIF(@sls_order_dt, ''),
    sls_ship_dt  = NULLIF(@sls_ship_dt, ''),
    sls_due_dt   = NULLIF(@sls_due_dt, ''),
    sls_sales    = NULLIF(@sls_sales, ''),
    sls_quantity = NULLIF(@sls_quantity, ''),
    sls_price    = NULLIF(TRIM(TRAILING '\r' FROM @sls_price), '');

SET @load_warnings = @@warning_count;
CALL dw_audit.end_load(@log_id, @load_warnings);

-- =============================================================================
-- Source system: ERP
-- =============================================================================

-- erp_loc_a101 ----------------------------------------------------------------
CALL dw_audit.start_load(@batch_id, 'bronze', 'erp_loc_a101', @log_id);

TRUNCATE TABLE bronze.erp_loc_a101;

LOAD DATA LOCAL INFILE 'D:/dev-sandbox/sql-data-warehouse-project/datasets/source_erp/LOC_A101.csv'
INTO TABLE bronze.erp_loc_a101
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(@cid, @cntry)
SET
    cid   = NULLIF(@cid, ''),
    cntry = NULLIF(TRIM(TRAILING '\r' FROM @cntry), '');

SET @load_warnings = @@warning_count;
CALL dw_audit.end_load(@log_id, @load_warnings);

-- erp_cust_az12 ---------------------------------------------------------------
CALL dw_audit.start_load(@batch_id, 'bronze', 'erp_cust_az12', @log_id);

TRUNCATE TABLE bronze.erp_cust_az12;

LOAD DATA LOCAL INFILE 'D:/dev-sandbox/sql-data-warehouse-project/datasets/source_erp/CUST_AZ12.csv'
INTO TABLE bronze.erp_cust_az12
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(@cid, @bdate, @gen)
SET
    cid   = NULLIF(@cid, ''),
    bdate = NULLIF(@bdate, ''),
    gen   = NULLIF(TRIM(TRAILING '\r' FROM @gen), '');

SET @load_warnings = @@warning_count;
CALL dw_audit.end_load(@log_id, @load_warnings);

-- erp_px_cat_g1v2 -------------------------------------------------------------
CALL dw_audit.start_load(@batch_id, 'bronze', 'erp_px_cat_g1v2', @log_id);

TRUNCATE TABLE bronze.erp_px_cat_g1v2;

LOAD DATA LOCAL INFILE 'D:/dev-sandbox/sql-data-warehouse-project/datasets/source_erp/PX_CAT_G1V2.csv'
INTO TABLE bronze.erp_px_cat_g1v2
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(@id, @cat, @subcat, @maintenance)
SET
    id          = NULLIF(@id, ''),
    cat         = NULLIF(@cat, ''),
    subcat      = NULLIF(@subcat, ''),
    maintenance = NULLIF(TRIM(TRAILING '\r' FROM @maintenance), '');

SET @load_warnings = @@warning_count;
CALL dw_audit.end_load(@log_id, @load_warnings);

-- =============================================================================
-- Summary of this run
-- =============================================================================
SELECT CONCAT('Bronze load completed in ',
              ROUND(TIMESTAMPDIFF(MICROSECOND, @batch_start, NOW(6)) / 1000000, 3),
              ' seconds') AS message;

SELECT table_name, status, rows_loaded, warning_count, duration_sec
FROM dw_audit.load_log
WHERE batch_id = @batch_id
ORDER BY log_id;
