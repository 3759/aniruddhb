CREATE OR REPLACE TABLE SCD_CONFIG (
  SRC_TABLE    VARCHAR,
  SCD1_TABLE   VARCHAR,
  SCD2_TABLE   VARCHAR,
  STREAM_NAME  VARCHAR,
  KEY_COL      VARCHAR,
  STAGE_PATH   VARCHAR,
  FILE_FORMAT  VARCHAR DEFAULT 'csv_t',
  IS_ACTIVE    BOOLEAN DEFAULT TRUE,
  RUN_ORDER    INT DEFAULT 1
);


INSERT INTO SCD_CONFIG
  (SRC_TABLE, SCD1_TABLE, SCD2_TABLE, STREAM_NAME, KEY_COL, STAGE_PATH) VALUES
('EMPLOYEE','EMP_SCD1','EMP_SCD2','emp_check','ID','@STAGE_DATA/Empload_20240521.csv');


CREATE TABLE IF NOT EXISTS SCD_RUN_LOG (
  RUN_TS     TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
  SRC_TABLE  VARCHAR,
  RESULT     VARCHAR
);





CREATE OR REPLACE PROCEDURE SP_LOAD_ALL_SCD()
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
  c1 CURSOR FOR
    SELECT SRC_TABLE, SCD1_TABLE, SCD2_TABLE, STREAM_NAME,
           KEY_COL, STAGE_PATH, FILE_FORMAT
    FROM SCD_CONFIG
    WHERE IS_ACTIVE = TRUE
    ORDER BY RUN_ORDER;
  v_src     VARCHAR;
  v_scd1    VARCHAR;
  v_scd2    VARCHAR;
  v_stream  VARCHAR;
  v_key     VARCHAR;
  v_path    VARCHAR;
  v_fmt     VARCHAR;
  v_res     VARCHAR;
  v_ok      INT DEFAULT 0;
  v_fail    INT DEFAULT 0;
BEGIN
  FOR rec IN c1 DO
    v_src    := rec.SRC_TABLE;
    v_scd1   := rec.SCD1_TABLE;
    v_scd2   := rec.SCD2_TABLE;
    v_stream := rec.STREAM_NAME;
    v_key    := rec.KEY_COL;
    v_path   := rec.STAGE_PATH;
    v_fmt    := rec.FILE_FORMAT;

    BEGIN
      CALL SP_LOAD_SCD(:v_src, :v_scd1, :v_scd2, :v_stream,
                       :v_key, :v_path, :v_fmt)
      INTO :v_res;
    EXCEPTION
      WHEN OTHER THEN
        v_res := 'FAILED for ' || v_src || ': ' || SQLERRM;
    END;

    INSERT INTO SCD_RUN_LOG (SRC_TABLE, RESULT)
    VALUES (:v_src, :v_res);

    IF (STARTSWITH(:v_res, 'FAILED')) THEN
      v_fail := v_fail + 1;
    ELSE
      v_ok := v_ok + 1;
    END IF;
  END FOR;

  RETURN 'Done. Success: ' || v_ok || ', Failed: ' || v_fail;
END;
$$;


CREATE OR REPLACE TASK scd_load_all_scd
  WAREHOUSE = COMPUTE_WH
  SCHEDULE = 'USING CRON 0 2 * * * Asia/Kolkata'
AS
  CALL SP_LOAD_ALL_SCD();

show procedures ;

show tasks;


ALTER TASK scd_load_all_scd RESUME;
EXECUTE TASK scd_load_all_scd;   -- test

ALTER TASK scd_load_all_scd SUSPEND; 


SELECT * FROM SCD_RUN_LOG ORDER BY RUN_TS DESC;
SELECT * FROM SCD_RUN_LOG WHERE STARTSWITH(RESULT,'FAILED');

SELECT name, state, error_message, scheduled_time
FROM TABLE(INFORMATION_SCHEMA.TASK_HISTORY())
ORDER BY scheduled_time DESC;

select * from EMPLOYEE;

select * from EMP_SCD1;

select * from EMP_SCD2;
