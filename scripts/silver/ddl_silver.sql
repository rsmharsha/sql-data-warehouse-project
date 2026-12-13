/*
===============================================================================
DDL Script: Create Silver Tables (MySQL 8)
===============================================================================
Purpose:
    Creates the six silver tables, dropping each one first if it exists.
    Running this script redefines the structure of the silver tables
    (and empties them).

Differences from the bronze tables:
    - Every table gets a metadata column, dwh_create_date: when the row was
      loaded into the warehouse. It does not come from the source; MySQL
      fills it automatically (DEFAULT CURRENT_TIMESTAMP).
      The dwh_ prefix marks columns added by the data warehouse.
    - crm_prd_info: new column cat_id (derived from prd_key), and the start
      and end dates are DATE instead of DATETIME (the source has no times).
    - crm_sales_details: order, ship and due dates are DATE instead of INT.

SQL Server to MySQL:
    DATETIME2 DEFAULT GETDATE()  ->  DATETIME DEFAULT CURRENT_TIMESTAMP
===============================================================================
*/

-- =============================================================================
-- Source system: CRM
-- =============================================================================

DROP TABLE IF EXISTS silver.crm_cust_info;
CREATE TABLE silver.crm_cust_info (
    cst_id              INT,
    cst_key             VARCHAR(50),
    cst_firstname       VARCHAR(50),
    cst_lastname        VARCHAR(50),
    cst_marital_status  VARCHAR(50),
    cst_gndr            VARCHAR(50),
    cst_create_date     DATE,
    dwh_create_date     DATETIME DEFAULT CURRENT_TIMESTAMP
);

DROP TABLE IF EXISTS silver.crm_prd_info;
CREATE TABLE silver.crm_prd_info (
    prd_id           INT,
    cat_id           VARCHAR(50),   -- new: category ID taken from prd_key
    prd_key          VARCHAR(50),
    prd_nm           VARCHAR(50),
    prd_cost         INT,
    prd_line         VARCHAR(50),
    prd_start_dt     DATE,          -- was DATETIME in bronze
    prd_end_dt       DATE,          -- was DATETIME in bronze
    dwh_create_date  DATETIME DEFAULT CURRENT_TIMESTAMP
);

DROP TABLE IF EXISTS silver.crm_sales_details;
CREATE TABLE silver.crm_sales_details (
    sls_ord_num      VARCHAR(50),
    sls_prd_key      VARCHAR(50),
    sls_cust_id      INT,
    sls_order_dt     DATE,          -- was INT (like 20101229) in bronze
    sls_ship_dt      DATE,          -- was INT in bronze
    sls_due_dt       DATE,          -- was INT in bronze
    sls_sales        INT,
    sls_quantity     INT,
    sls_price        INT,
    dwh_create_date  DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- =============================================================================
-- Source system: ERP
-- =============================================================================

DROP TABLE IF EXISTS silver.erp_loc_a101;
CREATE TABLE silver.erp_loc_a101 (
    cid              VARCHAR(50),
    cntry            VARCHAR(50),
    dwh_create_date  DATETIME DEFAULT CURRENT_TIMESTAMP
);

DROP TABLE IF EXISTS silver.erp_cust_az12;
CREATE TABLE silver.erp_cust_az12 (
    cid              VARCHAR(50),
    bdate            DATE,
    gen              VARCHAR(50),
    dwh_create_date  DATETIME DEFAULT CURRENT_TIMESTAMP
);

DROP TABLE IF EXISTS silver.erp_px_cat_g1v2;
CREATE TABLE silver.erp_px_cat_g1v2 (
    id               VARCHAR(50),
    cat              VARCHAR(50),
    subcat           VARCHAR(50),
    maintenance      VARCHAR(50),
    dwh_create_date  DATETIME DEFAULT CURRENT_TIMESTAMP
);
