/*
===============================================================================
Stored Procedure: Load Silver Layer (Bronze -> Silver) (MySQL 8)
===============================================================================
Purpose:
    Full load of all six silver tables from bronze: for each table,
    TRUNCATE, then INSERT the cleaned and standardized bronze data.
    Every load is recorded in dw_audit.load_log, and rows that cannot be
    fixed are kept in dw_audit.rejected_records with the reason.

    Unlike the bronze load, this CAN be a stored procedure in MySQL:
    it only uses INSERT ... SELECT, no LOAD DATA.

Error handling (MySQL's version of BEGIN TRY / BEGIN CATCH):
    DECLARE EXIT HANDLER FOR SQLEXCEPTION catches any error, reads the error
    number and message with GET DIAGNOSTICS, marks the current table as
    FAILED in the log with that message, then RESIGNAL passes the error on
    so whoever ran the procedure also sees it.

SQL Server to MySQL, used below:
    CREATE OR ALTER PROCEDURE  ->  DROP PROCEDURE IF EXISTS + CREATE PROCEDURE
    EXEC silver.load_silver    ->  CALL silver.load_silver();
    ISNULL(x, 0)               ->  IFNULL(x, 0)
    LEN(x)                     ->  CHAR_LENGTH(x)
    SUBSTRING(x, 7, LEN(x))    ->  SUBSTRING(x, 7)   (no length = rest of the text)
    GETDATE()                  ->  CURDATE() for dates
    CAST(CAST(int AS VARCHAR) AS DATE)  ->  STR_TO_DATE(int, '%Y%m%d')
    date - 1                   ->  DATE_SUB(date, INTERVAL 1 DAY)
                                   (in MySQL "date - 1" gives a number, not a date)
    integer division a / b     ->  a DIV b   (MySQL "/" gives decimals)

How to run:
    1. Create (or update) the procedure with the mysql command-line client,
       because this file uses DELIMITER:
           mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/silver/proc_load_silver.sql"
    2. Run it from anywhere, including Beekeeper Studio:
           CALL silver.load_silver();
===============================================================================
*/

DROP PROCEDURE IF EXISTS silver.load_silver;

DELIMITER $$

CREATE PROCEDURE silver.load_silver()
BEGIN
    DECLARE v_batch_id    CHAR(36)    DEFAULT UUID();
    DECLARE v_batch_start DATETIME(6) DEFAULT NOW(6);
    DECLARE v_log_id      INT         DEFAULT NULL;
    DECLARE v_warnings    INT         DEFAULT 0;

    -- Error handler: log the failure on the current table, then pass the error on
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            @err_no  = MYSQL_ERRNO,
            @err_msg = MESSAGE_TEXT;
        CALL dw_audit.fail_load(v_log_id, CONCAT('Error ', @err_no, ': ', @err_msg));
        RESIGNAL;
    END;

    -- =========================================================================
    -- Source system: CRM
    -- =========================================================================

    -- crm_cust_info -----------------------------------------------------------
    -- Fixes: trim names; map marital status and gender codes to full words;
    --        missing values become 'n/a'.
    -- Rejects: rows with no cst_id, and older duplicates of the same cst_id
    --          (only the newest row by cst_create_date is kept).
    CALL dw_audit.start_load(v_batch_id, 'silver', 'crm_cust_info', v_log_id);

    TRUNCATE TABLE silver.crm_cust_info;

    INSERT INTO dw_audit.rejected_records
        (batch_id, layer, table_name, record_key, reason, record_data)
    SELECT
        v_batch_id,
        'silver',
        'crm_cust_info',
        IFNULL(CAST(cst_id AS CHAR), 'NULL'),
        CASE
            WHEN cst_id IS NULL THEN 'Missing primary key: cst_id is NULL'
            ELSE 'Duplicate cst_id: older version, newest record kept'
        END,
        JSON_OBJECT(
            'cst_id', cst_id, 'cst_key', cst_key,
            'cst_firstname', cst_firstname, 'cst_lastname', cst_lastname,
            'cst_marital_status', cst_marital_status, 'cst_gndr', cst_gndr,
            'cst_create_date', cst_create_date
        )
    FROM (
        SELECT
            *,
            ROW_NUMBER() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC) AS flag_last
        FROM bronze.crm_cust_info
    ) t
    WHERE cst_id IS NULL OR flag_last > 1;

    INSERT INTO silver.crm_cust_info (
        cst_id, cst_key, cst_firstname, cst_lastname,
        cst_marital_status, cst_gndr, cst_create_date
    )
    SELECT
        cst_id,
        cst_key,
        TRIM(cst_firstname) AS cst_firstname,
        TRIM(cst_lastname)  AS cst_lastname,
        CASE UPPER(TRIM(cst_marital_status))
            WHEN 'S' THEN 'Single'
            WHEN 'M' THEN 'Married'
            ELSE 'n/a'
        END AS cst_marital_status,
        CASE UPPER(TRIM(cst_gndr))
            WHEN 'F' THEN 'Female'
            WHEN 'M' THEN 'Male'
            ELSE 'n/a'
        END AS cst_gndr,
        cst_create_date
    FROM (
        SELECT
            *,
            ROW_NUMBER() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC) AS flag_last
        FROM bronze.crm_cust_info
        WHERE cst_id IS NOT NULL
    ) t
    WHERE flag_last = 1;

    SET v_warnings = @@warning_count;
    CALL dw_audit.end_load(v_log_id, v_warnings);

    -- crm_prd_info ------------------------------------------------------------
    -- Derives: cat_id (first 5 characters of prd_key, '-' replaced by '_')
    --          and prd_key (from character 7 on), to join with the
    --          category table and the sales table.
    -- Fixes: missing cost becomes 0; product line codes become full words;
    --        dates lose the useless time part; the end date is rebuilt as
    --        the day before the next start date of the same product
    --        (the source end dates were often before the start dates).
    CALL dw_audit.start_load(v_batch_id, 'silver', 'crm_prd_info', v_log_id);

    TRUNCATE TABLE silver.crm_prd_info;

    INSERT INTO silver.crm_prd_info (
        prd_id, cat_id, prd_key, prd_nm, prd_cost,
        prd_line, prd_start_dt, prd_end_dt
    )
    SELECT
        prd_id,
        REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_') AS cat_id,
        SUBSTRING(prd_key, 7)                       AS prd_key,
        prd_nm,
        IFNULL(prd_cost, 0)                         AS prd_cost,
        CASE UPPER(TRIM(prd_line))
            WHEN 'M' THEN 'Mountain'
            WHEN 'R' THEN 'Road'
            WHEN 'S' THEN 'Other Sales'
            WHEN 'T' THEN 'Touring'
            ELSE 'n/a'
        END                                         AS prd_line,
        CAST(prd_start_dt AS DATE)                  AS prd_start_dt,
        CAST(
            DATE_SUB(
                LEAD(prd_start_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt),
                INTERVAL 1 DAY
            ) AS DATE
        )                                           AS prd_end_dt
    FROM bronze.crm_prd_info;

    SET v_warnings = @@warning_count;
    CALL dw_audit.end_load(v_log_id, v_warnings);

    -- crm_sales_details -------------------------------------------------------
    -- Fixes: date numbers become real dates; 0 or wrong-length values
    --        become NULL.
    -- Business rules for sales and price (agreed with the source experts
    -- in the video):
    --   * sales missing, 0 or less, or not equal to quantity x price
    --       -> recalculate sales = quantity x ABS(price)
    --   * price missing or 0  -> derive price = sales / quantity
    --   * price negative      -> make it positive
    CALL dw_audit.start_load(v_batch_id, 'silver', 'crm_sales_details', v_log_id);

    TRUNCATE TABLE silver.crm_sales_details;

    INSERT INTO silver.crm_sales_details (
        sls_ord_num, sls_prd_key, sls_cust_id,
        sls_order_dt, sls_ship_dt, sls_due_dt,
        sls_sales, sls_quantity, sls_price
    )
    SELECT
        sls_ord_num,
        sls_prd_key,
        sls_cust_id,
        CASE
            WHEN sls_order_dt = 0 OR CHAR_LENGTH(sls_order_dt) != 8 THEN NULL
            ELSE STR_TO_DATE(sls_order_dt, '%Y%m%d')
        END AS sls_order_dt,
        CASE
            WHEN sls_ship_dt = 0 OR CHAR_LENGTH(sls_ship_dt) != 8 THEN NULL
            ELSE STR_TO_DATE(sls_ship_dt, '%Y%m%d')
        END AS sls_ship_dt,
        CASE
            WHEN sls_due_dt = 0 OR CHAR_LENGTH(sls_due_dt) != 8 THEN NULL
            ELSE STR_TO_DATE(sls_due_dt, '%Y%m%d')
        END AS sls_due_dt,
        CASE
            WHEN sls_sales IS NULL
              OR sls_sales <= 0
              OR sls_sales != sls_quantity * ABS(sls_price)
                THEN sls_quantity * ABS(sls_price)
            ELSE sls_sales
        END AS sls_sales,
        sls_quantity,
        CASE
            WHEN sls_price IS NULL OR sls_price = 0
                THEN sls_sales DIV NULLIF(sls_quantity, 0)
            WHEN sls_price < 0
                THEN ABS(sls_price)
            ELSE sls_price
        END AS sls_price
    FROM bronze.crm_sales_details;

    SET v_warnings = @@warning_count;
    CALL dw_audit.end_load(v_log_id, v_warnings);

    -- =========================================================================
    -- Source system: ERP
    -- =========================================================================

    -- erp_cust_az12 -----------------------------------------------------------
    -- Fixes: remove the 'NAS' prefix from older customer IDs so they match
    --        cst_key in crm_cust_info; birth dates in the future become NULL;
    --        gender values (F, M, Female, Male, blanks, NULL) become
    --        Female / Male / n/a.
    CALL dw_audit.start_load(v_batch_id, 'silver', 'erp_cust_az12', v_log_id);

    TRUNCATE TABLE silver.erp_cust_az12;

    INSERT INTO silver.erp_cust_az12 (cid, bdate, gen)
    SELECT
        CASE
            WHEN cid LIKE 'NAS%' THEN SUBSTRING(cid, 4)
            ELSE cid
        END AS cid,
        CASE
            WHEN bdate > CURDATE() THEN NULL
            ELSE bdate
        END AS bdate,
        CASE
            WHEN UPPER(TRIM(gen)) IN ('F', 'FEMALE') THEN 'Female'
            WHEN UPPER(TRIM(gen)) IN ('M', 'MALE')   THEN 'Male'
            ELSE 'n/a'
        END AS gen
    FROM bronze.erp_cust_az12;

    SET v_warnings = @@warning_count;
    CALL dw_audit.end_load(v_log_id, v_warnings);

    -- erp_loc_a101 ------------------------------------------------------------
    -- Fixes: remove the '-' from customer IDs so they match cst_key;
    --        country codes become full names (DE, US, USA); blanks and
    --        NULL become 'n/a'; extra spaces are trimmed.
    CALL dw_audit.start_load(v_batch_id, 'silver', 'erp_loc_a101', v_log_id);

    TRUNCATE TABLE silver.erp_loc_a101;

    INSERT INTO silver.erp_loc_a101 (cid, cntry)
    SELECT
        REPLACE(cid, '-', '') AS cid,
        CASE
            WHEN TRIM(cntry) = 'DE'          THEN 'Germany'
            WHEN TRIM(cntry) IN ('US', 'USA') THEN 'United States'
            WHEN cntry IS NULL OR TRIM(cntry) = '' THEN 'n/a'
            ELSE TRIM(cntry)
        END AS cntry
    FROM bronze.erp_loc_a101;

    SET v_warnings = @@warning_count;
    CALL dw_audit.end_load(v_log_id, v_warnings);

    -- erp_px_cat_g1v2 ---------------------------------------------------------
    -- No issues found: copied as it is (still loaded, to keep every
    -- table flowing through the same layers).
    CALL dw_audit.start_load(v_batch_id, 'silver', 'erp_px_cat_g1v2', v_log_id);

    TRUNCATE TABLE silver.erp_px_cat_g1v2;

    INSERT INTO silver.erp_px_cat_g1v2 (id, cat, subcat, maintenance)
    SELECT id, cat, subcat, maintenance
    FROM bronze.erp_px_cat_g1v2;

    SET v_warnings = @@warning_count;
    CALL dw_audit.end_load(v_log_id, v_warnings);

    -- =========================================================================
    -- Summary of this run
    -- =========================================================================
    SELECT CONCAT('Silver load completed in ',
                  ROUND(TIMESTAMPDIFF(MICROSECOND, v_batch_start, NOW(6)) / 1000000, 3),
                  ' seconds') AS message;

    SELECT table_name, status, rows_loaded, rows_rejected, warning_count, duration_sec
    FROM dw_audit.load_log
    WHERE batch_id = v_batch_id
    ORDER BY log_id;
END$$

DELIMITER ;
