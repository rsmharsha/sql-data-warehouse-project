/*
===============================================================================
Audit: Load Log, Rejected Records and Logging Procedures (MySQL 8)
===============================================================================
Purpose:
    1. dw_audit.load_log records every table load: start and end time,
       duration, rows loaded, rows rejected, warnings and any error message.
       This replaces the PRINT messages used in the SQL Server version.
       MySQL has no PRINT, and a log table is better anyway: the history of
       every run can be queried.

    2. dw_audit.rejected_records keeps every source row that a load
       deliberately left out (for example a customer with no ID, or an older
       duplicate), with the reason and the full original row as JSON.
       So every bronze row is accounted for:
           bronze rows = silver rows + rejected rows

Status values in load_log:
    RUNNING  the load started and has not finished. If the script stopped,
             this row stays RUNNING: that load failed.
    SUCCESS  finished with at least one row.
    EMPTY    finished with 0 rows: the source was empty, or a load failed
             but the client kept going (the interactive mysql "source"
             command does this).
    FAILED   a stored procedure caught an error; see error_message.

Warning:
    This script DROPS and recreates both tables, so it clears the audit
    history. Run it once at setup, or when the audit design changes.

How to run this script:
    It uses DELIMITER, which is a command of the mysql command-line client,
    not of the MySQL server. GUI tools like Beekeeper Studio do not support
    it, so run this file with the mysql client:
        mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/audit/ddl_audit.sql"

Usage (inside any load script or procedure):
    CALL dw_audit.start_load(batch_id, 'silver', 'crm_cust_info', log_id);
    ... truncate and load the table ...
    SET warnings = @@warning_count;   -- right after the load statement
    CALL dw_audit.end_load(log_id, warnings);
    -- inside an error handler:
    CALL dw_audit.fail_load(log_id, 'error text');
===============================================================================
*/

DROP TABLE IF EXISTS dw_audit.load_log;
CREATE TABLE dw_audit.load_log (
    log_id        INT AUTO_INCREMENT PRIMARY KEY,
    batch_id      CHAR(36)      NOT NULL,  -- same value for every table in one run
    layer         VARCHAR(20)   NOT NULL,  -- bronze, silver or gold
    table_name    VARCHAR(64)   NOT NULL,
    status        VARCHAR(20)   NOT NULL,  -- RUNNING, SUCCESS, EMPTY or FAILED
    start_time    DATETIME(6)   NOT NULL,
    end_time      DATETIME(6)   NULL,
    duration_sec  DECIMAL(10,3) NULL,
    rows_loaded   INT           NULL,
    rows_rejected INT           NULL,      -- rows sent to dw_audit.rejected_records
    warning_count INT           NULL,      -- warnings raised by the load statement
    error_message VARCHAR(1000) NULL       -- filled only when status = FAILED
);

DROP TABLE IF EXISTS dw_audit.rejected_records;
CREATE TABLE dw_audit.rejected_records (
    rejected_id   BIGINT AUTO_INCREMENT PRIMARY KEY,
    batch_id      CHAR(36)      NOT NULL,  -- links to dw_audit.load_log.batch_id
    layer         VARCHAR(20)   NOT NULL,  -- the layer that rejected the row
    table_name    VARCHAR(64)   NOT NULL,  -- the table the row was meant for
    record_key    VARCHAR(100)  NULL,      -- the row's key, to find it quickly
    reason        VARCHAR(200)  NOT NULL,  -- why the row was left out
    record_data   JSON          NOT NULL,  -- the full original row
    rejected_at   DATETIME(6)   NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
);

DROP PROCEDURE IF EXISTS dw_audit.start_load;
DROP PROCEDURE IF EXISTS dw_audit.end_load;
DROP PROCEDURE IF EXISTS dw_audit.fail_load;

DELIMITER $$

-- Writes a 'RUNNING' row and returns its id through p_log_id
CREATE PROCEDURE dw_audit.start_load(
    IN  p_batch_id CHAR(36),
    IN  p_layer    VARCHAR(20),
    IN  p_table    VARCHAR(64),
    OUT p_log_id   INT
)
BEGIN
    INSERT INTO dw_audit.load_log (batch_id, layer, table_name, status, start_time)
    VALUES (p_batch_id, p_layer, p_table, 'RUNNING', NOW(6));

    SET p_log_id = LAST_INSERT_ID();
END$$

-- Marks the row 'SUCCESS' (or 'EMPTY' if 0 rows) and fills in end time,
-- duration, rows loaded, rows rejected and warnings
CREATE PROCEDURE dw_audit.end_load(
    IN p_log_id   INT,
    IN p_warnings INT
)
BEGIN
    DECLARE v_batch    CHAR(36);
    DECLARE v_layer    VARCHAR(20);
    DECLARE v_table    VARCHAR(64);
    DECLARE v_rejected INT;

    SELECT batch_id, layer, table_name
    INTO v_batch, v_layer, v_table
    FROM dw_audit.load_log
    WHERE log_id = p_log_id;

    -- The table name is only known at run time, so the row count
    -- uses a prepared (dynamic) statement
    SET @count_sql = CONCAT('SELECT COUNT(*) INTO @rows_loaded FROM `',
                            v_layer, '`.`', v_table, '`');
    PREPARE count_stmt FROM @count_sql;
    EXECUTE count_stmt;
    DEALLOCATE PREPARE count_stmt;

    SELECT COUNT(*) INTO v_rejected
    FROM dw_audit.rejected_records
    WHERE batch_id = v_batch AND layer = v_layer AND table_name = v_table;

    UPDATE dw_audit.load_log
    SET status        = CASE WHEN @rows_loaded = 0 THEN 'EMPTY' ELSE 'SUCCESS' END,
        end_time      = NOW(6),
        duration_sec  = TIMESTAMPDIFF(MICROSECOND, start_time, NOW(6)) / 1000000,
        rows_loaded   = @rows_loaded,
        rows_rejected = v_rejected,
        warning_count = p_warnings
    WHERE log_id = p_log_id;
END$$

-- Marks the row 'FAILED' and stores the error message
-- (called from the error handler of a load procedure)
CREATE PROCEDURE dw_audit.fail_load(
    IN p_log_id  INT,
    IN p_message VARCHAR(1000)
)
BEGIN
    UPDATE dw_audit.load_log
    SET status        = 'FAILED',
        end_time      = NOW(6),
        duration_sec  = TIMESTAMPDIFF(MICROSECOND, start_time, NOW(6)) / 1000000,
        error_message = p_message
    WHERE log_id = p_log_id;
END$$

DELIMITER ;
