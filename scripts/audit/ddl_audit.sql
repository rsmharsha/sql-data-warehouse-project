/*
===============================================================================
Audit Log: Table and Logging Procedures (MySQL 8)
===============================================================================
Purpose:
    Records every table load in dw_audit.load_log: when it started and
    ended, how long it took, how many rows it loaded and how many
    warnings MySQL raised while loading.

    This replaces the PRINT messages used in the SQL Server version.
    MySQL has no PRINT, and a log table is better anyway: you can query
    the history of every run instead of scrolling through messages.

How a failed load shows up:
    start_load writes a row with status 'RUNNING'. end_load changes it to
    'SUCCESS', or to 'EMPTY' if the table has 0 rows after the load.
    - 'RUNNING' with no end_time: the load failed and the script stopped.
    - 'EMPTY': the file had no data, or the load failed but the client kept
      going (the interactive mysql "source" command does this).
    Find problems with:
        SELECT * FROM dw_audit.load_log WHERE status IN ('RUNNING', 'EMPTY');

How to run this script:
    It uses DELIMITER, which is a command of the mysql command-line client,
    not of the MySQL server. GUI tools like Beekeeper Studio do not support
    it, so run this file with the mysql client:
        mysql -u root -p -e "source D:/dev-sandbox/sql-data-warehouse-project/scripts/audit/ddl_audit.sql"

Usage (inside any load script):
    CALL dw_audit.start_load(@batch_id, 'bronze', 'crm_cust_info', @log_id);
    ... truncate and load the table ...
    SET @load_warnings = @@warning_count;   -- must come right after the load
    CALL dw_audit.end_load(@log_id, @load_warnings);
===============================================================================
*/

CREATE TABLE IF NOT EXISTS dw_audit.load_log (
    log_id        INT AUTO_INCREMENT PRIMARY KEY,
    batch_id      CHAR(36)      NOT NULL,  -- same value for every table in one run
    layer         VARCHAR(20)   NOT NULL,  -- bronze, silver or gold
    table_name    VARCHAR(64)   NOT NULL,
    status        VARCHAR(20)   NOT NULL,  -- RUNNING, SUCCESS or EMPTY
    start_time    DATETIME(6)   NOT NULL,
    end_time      DATETIME(6)   NULL,
    duration_sec  DECIMAL(10,3) NULL,
    rows_loaded   INT           NULL,
    warning_count INT           NULL       -- warnings raised by the load statement
);

DROP PROCEDURE IF EXISTS dw_audit.start_load;
DROP PROCEDURE IF EXISTS dw_audit.end_load;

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

-- Marks the row as 'SUCCESS' (or 'EMPTY' if 0 rows) and fills in
-- end time, duration, rows and warnings
CREATE PROCEDURE dw_audit.end_load(
    IN p_log_id   INT,
    IN p_warnings INT
)
BEGIN
    DECLARE v_layer VARCHAR(20);
    DECLARE v_table VARCHAR(64);

    SELECT layer, table_name
    INTO v_layer, v_table
    FROM dw_audit.load_log
    WHERE log_id = p_log_id;

    -- The table name is only known at run time, so the row count
    -- uses a prepared (dynamic) statement
    SET @count_sql = CONCAT('SELECT COUNT(*) INTO @rows_loaded FROM `',
                            v_layer, '`.`', v_table, '`');
    PREPARE count_stmt FROM @count_sql;
    EXECUTE count_stmt;
    DEALLOCATE PREPARE count_stmt;

    UPDATE dw_audit.load_log
    SET status        = CASE WHEN @rows_loaded = 0 THEN 'EMPTY' ELSE 'SUCCESS' END,
        end_time      = NOW(6),
        duration_sec  = TIMESTAMPDIFF(MICROSECOND, start_time, NOW(6)) / 1000000,
        rows_loaded   = @rows_loaded,
        warning_count = p_warnings
    WHERE log_id = p_log_id;
END$$

DELIMITER ;
