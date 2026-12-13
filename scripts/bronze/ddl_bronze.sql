/*
===============================================================================
DDL Script: Create Bronze Tables (MySQL 8)
===============================================================================
Purpose:
    Creates the six bronze tables, dropping each one first if it exists.
    Running this script redefines the structure of the bronze tables
    (and empties them).

Rules for the bronze layer:
    - Column names match the source CSV headers one to one.
    - Table names follow <source system>_<source table name>,
      for example crm_cust_info or erp_loc_a101.
    - No transformations and no data model: data lands as it arrives.

SQL Server to MySQL:
    IF OBJECT_ID('bronze.x', 'U') IS NOT NULL DROP TABLE bronze.x;
    becomes simply
    DROP TABLE IF EXISTS bronze.x;
    NVARCHAR(50) becomes VARCHAR(50) (the databases use utf8mb4).
===============================================================================
*/

-- =============================================================================
-- Source system: CRM
-- =============================================================================

DROP TABLE IF EXISTS bronze.crm_cust_info;
CREATE TABLE bronze.crm_cust_info (
    cst_id              INT,
    cst_key             VARCHAR(50),
    cst_firstname       VARCHAR(50),
    cst_lastname        VARCHAR(50),
    cst_marital_status  VARCHAR(50),
    cst_gndr            VARCHAR(50),
    cst_create_date     DATE
);

DROP TABLE IF EXISTS bronze.crm_prd_info;
CREATE TABLE bronze.crm_prd_info (
    prd_id        INT,
    prd_key       VARCHAR(50),
    prd_nm        VARCHAR(50),
    prd_cost      INT,
    prd_line      VARCHAR(50),
    prd_start_dt  DATETIME,
    prd_end_dt    DATETIME
);

-- Order, ship and due dates arrive as numbers like 20101229 (some are 0),
-- so they stay INT here and are converted to DATE in the silver layer
DROP TABLE IF EXISTS bronze.crm_sales_details;
CREATE TABLE bronze.crm_sales_details (
    sls_ord_num   VARCHAR(50),
    sls_prd_key   VARCHAR(50),
    sls_cust_id   INT,
    sls_order_dt  INT,
    sls_ship_dt   INT,
    sls_due_dt    INT,
    sls_sales     INT,
    sls_quantity  INT,
    sls_price     INT
);

-- =============================================================================
-- Source system: ERP
-- =============================================================================

DROP TABLE IF EXISTS bronze.erp_loc_a101;
CREATE TABLE bronze.erp_loc_a101 (
    cid    VARCHAR(50),
    cntry  VARCHAR(50)
);

DROP TABLE IF EXISTS bronze.erp_cust_az12;
CREATE TABLE bronze.erp_cust_az12 (
    cid    VARCHAR(50),
    bdate  DATE,
    gen    VARCHAR(50)
);

DROP TABLE IF EXISTS bronze.erp_px_cat_g1v2;
CREATE TABLE bronze.erp_px_cat_g1v2 (
    id           VARCHAR(50),
    cat          VARCHAR(50),
    subcat       VARCHAR(50),
    maintenance  VARCHAR(50)
);
