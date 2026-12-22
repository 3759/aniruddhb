--s3://anisnow/source/Empload_20240521.csv


desc file format csv_t;
CREATE OR REPLACE FILE FORMAT csv_t
  TYPE = 'CSV'
  RECORD_DELIMITER = '\n'
  FIELD_DELIMITER = ','
  SKIP_HEADER = 1
  PARSE_HEADER = FALSE
  DATE_FORMAT = 'DD-MM-YYYY'
  TIME_FORMAT = 'AUTO'
  TIMESTAMP_FORMAT = 'AUTO'
  BINARY_FORMAT = 'HEX'
  ESCAPE = 'NONE'
  ESCAPE_UNENCLOSED_FIELD = '\\'
  TRIM_SPACE = TRUE
  FIELD_OPTIONALLY_ENCLOSED_BY = '"'
  NULL_IF = ('\\N', 'NULL', '')
  COMPRESSION = 'AUTO'
  ERROR_ON_COLUMN_COUNT_MISMATCH = FALSE
  VALIDATE_UTF8 = TRUE
  SKIP_BLANK_LINES = TRUE
  REPLACE_INVALID_CHARACTERS = FALSE
  EMPTY_FIELD_AS_NULL = TRUE
  SKIP_BYTE_ORDER_MARK = TRUE
  ENCODING = 'UTF8';

CREATE or replace STORAGE INTEGRATION s3_int
  TYPE = EXTERNAL_STAGE
  STORAGE_PROVIDER = 'S3'
  ENABLED = TRUE
  STORAGE_AWS_ROLE_ARN = 'arn:aws:iam::241542205318:role/awsdatainjestion'
  STORAGE_ALLOWED_LOCATIONS = ('s3://anisnow/source/');


  
 
DESC INTEGRATION s3_int; -- values to paste into AWS


CREATE OR REPLACE STAGE STAGE_DATA
  URL = 's3://anisnow/source/'
  STORAGE_INTEGRATION = s3_int
  FILE_FORMAT = csv_t;


  list @STAGE_DATA

  SHOW STAGES

====STEP 2


SHOW STORAGE INTEGRATIONS  ;
SHOW STAGES;
LIST @STAGE_DATA;
SELECT $1, $2, $3 FROM @STAGE_DATA/Empload_20240521.csv;
 
-- only when you really want to delete a file:
-- REMOVE @STAGE_DATA/Empload_20240521.csv;
select * from   @stage_data/s3://anisnow/source/Empload_20240521.csv


SELECT $1, $2, $3, $4, $5, $6, $7
FROM @stage_data/Empload_20240521.csv
(FILE_FORMAT => 'csv_t');---connection established





---step 3


CREATE OR REPLACE TABLE EMPLOYEE (
  ID INT, Name VARCHAR, Email VARCHAR, Phoneno VARCHAR,
  Address VARCHAR, Companyname VARCHAR, Exp VARCHAR);
 
CREATE OR REPLACE TABLE EMP_SCD1 LIKE EMPLOYEE; -- same columns
 
CREATE OR REPLACE TABLE EMP_SCD2 (
  ID INT,
  Name VARCHAR,
  Email VARCHAR,
  Phoneno VARCHAR,
  Address VARCHAR,
  Companyname VARCHAR,
  Exp VARCHAR,
  start_time DATE,
  end_time DATE DEFAULT TO_DATE('01-01-2999', 'DD-MM-YYYY'),
  current_flag_status BOOLEAN
);

step4 


CREATE OR REPLACE STREAM emp_check ON TABLE EMP_SCD1;
 
SELECT * FROM emp_check; -- 


step 5


CREATE OR REPLACE TASK emp_src_truncate
  WAREHOUSE =COMPUTE_WH
  SCHEDULE = 'USING CRON 0 2 * * * Asia/Kolkata'
AS
  TRUNCATE TABLE EMPLOYEE;



step 6


CREATE OR REPLACE TASK emp_file_to_src_table
  WAREHOUSE = COMPUTE_WH
  AFTER emp_src_truncate
AS
  COPY INTO EMPLOYEE
  FROM @STAGE_DATA
  FILE_FORMAT =csv_t;






step 7


CREATE OR REPLACE TASK emp_scd1
  WAREHOUSE = COMPUTE_WH
  AFTER emp_file_to_src_table
AS
  MERGE INTO EMP_SCD1 emp
  USING EMPLOYEE src
  ON emp.ID = src.ID
  WHEN MATCHED AND (
       emp.Name        IS DISTINCT FROM src.Name
    OR emp.Email       IS DISTINCT FROM src.Email
    OR emp.Phoneno     IS DISTINCT FROM src.Phoneno
    OR emp.Address     IS DISTINCT FROM src.Address
    OR emp.Companyname IS DISTINCT FROM src.Companyname
    OR emp.Exp         IS DISTINCT FROM src.Exp)
  THEN UPDATE SET
    emp.Name = src.Name, emp.Email = src.Email,
    emp.Phoneno = src.Phoneno, emp.Address = src.Address,
    emp.Companyname = src.Companyname, emp.Exp = src.Exp
  WHEN NOT MATCHED THEN INSERT
    (ID, Name, Email, Phoneno, Address, Companyname, Exp)
  VALUES (src.ID, src.Name, src.Email, src.Phoneno,
          src.Address, src.Companyname, src.Exp);


          ----setp8


          CREATE OR REPLACE TASK emp_scd2
  WAREHOUSE = COMPUTE_WH
  AFTER emp_scd1
  WHEN SYSTEM$STREAM_HAS_DATA('emp_check')
AS
  MERGE INTO EMP_SCD2 emp
  USING (SELECT * FROM emp_check) chk
  ON emp.ID = chk.ID
     AND emp.current_flag_status = TRUE
     AND chk.METADATA$ACTION = 'DELETE' -- only old values match
  WHEN MATCHED THEN UPDATE SET          -- close old version
    emp.end_time = CURRENT_DATE,
    emp.current_flag_status = FALSE
  WHEN NOT MATCHED
     AND chk.METADATA$ACTION = 'INSERT' -- add new version
  THEN INSERT
    (ID, Name, Email, Phoneno, Address, Companyname, Exp,
     start_time, end_time, current_flag_status)
  VALUES (chk.ID, chk.Name, chk.Email, chk.Phoneno, chk.Address,
          chk.Companyname, chk.Exp,
          CURRENT_DATE, '2999-01-01', TRUE);


----9
show TASKS;


ALTER TASK emp_scd2 RESUME;                -- 4
ALTER TASK emp_scd1 RESUME;                -- 3
ALTER TASK emp_file_to_src_table RESUME;   -- 2
ALTER TASK emp_src_truncate RESUME;        -- 1 (root, last)


EXECUTE TASK emp_src_truncate;             -- test run now
 
ALTER TASK emp_src_truncate SUSPEND;       -- stop the whole chain


--10


SHOW TASKS; -- state = started?
 
SELECT name, state, error_message, scheduled_time
FROM TABLE(INFORMATION_SCHEMA.TASK_HISTORY())
ORDER BY scheduled_time DESC;
 
SELECT * FROM EMPLOYEE;  -- today's file
SELECT * FROM EMP_SCD1;
select * from emp_check;-- latest values
SELECT * FROM EMP_SCD2 ORDER BY ID, start_time; -- history



truncate table  EMPLOYEE;  -- today's file
truncate table  EMP_SCD1;
drop stream  emp_check;-- latest values
truncate table EMP_SCD2; -- history

 
-- should return no rows:
SELECT ID, COUNT(*) FROM EMP_SCD2
WHERE current_flag_status GROUP BY ID HAVING COUNT(*) > 1;



SELECT * FROM EMPLOYEE WHERE ID IN (
  SELECT ID FROM EMPLOYEE GROUP BY ID HAVING COUNT(*) > 1
) ORDER BY ID;







  
