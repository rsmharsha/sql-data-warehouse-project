/*
===============================================================================
Create Databases for the Data Warehouse (MySQL 8)
===============================================================================
Purpose:
    Creates one database for each layer: bronze, silver and gold.
    In MySQL a schema IS a database, so the SQL Server setup
    (one DataWarehouse database with bronze/silver/gold schemas)
    becomes three separate databases here.

    Also creates dw_audit, which holds the ETL load log
    (see scripts/audit/ddl_audit.sql).

Warning:
    The DROP lines are commented out on purpose. Uncomment them only if
    you want to delete all layers and their data and start from scratch.
===============================================================================
*/

-- DROP DATABASE IF EXISTS bronze;
-- DROP DATABASE IF EXISTS silver;
-- DROP DATABASE IF EXISTS gold;
-- DROP DATABASE IF EXISTS dw_audit;

CREATE DATABASE IF NOT EXISTS bronze   DEFAULT CHARACTER SET utf8mb4;
CREATE DATABASE IF NOT EXISTS silver   DEFAULT CHARACTER SET utf8mb4;
CREATE DATABASE IF NOT EXISTS gold     DEFAULT CHARACTER SET utf8mb4;
CREATE DATABASE IF NOT EXISTS dw_audit DEFAULT CHARACTER SET utf8mb4;
