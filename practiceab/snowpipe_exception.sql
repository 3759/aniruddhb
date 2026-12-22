///1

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
select $1,$2,$3 from @STAGE_DATA/Empload1.csv


////2

 CREATE OR REPLACE PIPE awspipe
  AUTO_INGEST = TRUE
AS
  COPY INTO emp2
  FROM @STAGE_DATA;


create table emp2 as select * from EMPLOYEE  where 1=0;


show pipes;



/*notification_channel
arn:aws:sqs:us-east-1:938050482062:sf-snowpipe-AIDA5U2BKN6HC7VVCMRXJ-PVXH_EoRpZS2gQNeSaH-FQ    ---> basically this thing added in notification part of snowai bucket and making sure all bicket object check and at last bive sis avove arn and updte it 


select * from emp2;

error_integration
*/
///3 post uploading file one after another
select * from emp2;


truncate table emp2;

//////tracking pipe
  
ALTER PIPE emp_pipe SET PIPE_EXECUTION_PAUSED = TRUE;

select * from awspipe;
ALTER PIPE awspipe SET PIPE_EXECUTION_PAUSED = FALSE;
SELECT SYSTEM$PIPE_STATUS('awspipe');   -- executionState: PAUSED or RUNNING
ALTER PIPE awspipe SET PIPE_EXECUTION_PAUSED = TRUE;  -- stop loading from S3
ALTER TASK awspipe SUSPEND;                           -- stop SCD1 (and SCD2 with it)

///check credit use for pipe 


show stages;

list @STAGE_DATA_INTERNAL

SELECT *
FROM TABLE(INFORMATION_SCHEMA.PIPE_USAGE_HISTORY(
       DATE_RANGE_START => DATEADD('hour', -12, CURRENT_TIMESTAMP()),
       PIPE_NAME => 'awspipe'));



/// mpw us pipe for uplading not alike format file and get email notfication 


/*Error Monitoring

So as a Next step when we have created snowpipe there would be one challenge ,
how to handle the error failure?
How we will get notified ?
How to set up the email alert?

For this we need to do the follow steps

1- CREATE SNS topic. ( standard with everyone can publish and subscribe.

arn:aws:sns:us-east-1:241542205318:snowpipealert.fifo 

2- Now in SNS topic create subscription : Protocol select Email and enter the destination email address.

mark it arn
arn:aws:sns:us-east-1:241542205318:snowpipealert.fifo
add mail 
verify from email 

3- As soon as you create subscription , you will get one email and there link to confirm so complete that.

4- Now head to IAM and create Policies.
Copy Topic ARN in Resource in Policies.

arn:aws:sns:us-east-1:241542205318:snowpipealert.fifo add the and name it 

5- After that assign that policy to Role.


------------ Notification Integration---


CREATE  or replace NOTIFICATION INTEGRATION email
enabled=true
Type=QUEUE
NOTIFICATION_PROVIDER=AWS_SNS
DIRECTION=OUTBOUND
AWS_SNS_TOPIC_ARN='arn:aws:sns:us-east-1:490004626059:snowpipealert'   ----from topic arn 
AWS_SNS_ROLE_ARN='arn:aws:iam::490004626059:role/AWS_data_ingestion';  --sns policy combine with current role and copy arn here from aws 


6- Create error Integration

The list continues beyond what is visible in the screenshot, since the slide is cut off after step 6. */



show pipes


alter pipe awspipe 
set error_integration=email  ( pot pint 5   & 6 )



///  now updalod a random file in s3 bucket 


///u will get email notfication like file nis not recodnized 



=================status table loader properly 
SELECT file_name, status, first_error_message, last_load_time
FROM TABLE(INFORMATION_SCHEMA.COPY_HISTORY(
       TABLE_NAME => 'EMP2',
       START_TIME => DATEADD(hour, -24, CURRENT_TIMESTAMP())))
WHERE status <> 'Loaded'
ORDER BY last_load_time DESC;