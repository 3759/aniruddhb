--csv


create or replace file format   CSVone
type='CSV';

show file formats;

desc file format csvone;

create or replace file format csvone
type='CSV'
FIELD_DELIMITER=','
FILE_EXTENSION='\n'
SKIP_HEADER=1
FIELD_OPTIONALLY_ENCLOSED_BY='"'
DATE_FORMAT='DD-MM-YYYY'
SKIP_BLANK_LINES=TRUE
ERROR_ON_COLUMN_COUNT_MISMATCH=FALSE;


show file formats;

desc file format csvone;

select current_date();



show stages;

list @%Customers;


list @ani_stage;

create or replace stage ani_stage
file_format=csvone;

desc 

desc file format csvone;

create or replace table customer_v1
(Empid int,
Name varchar,
Address  varchar,
COMPANYNAME  varchar,
Joinindate date,
Country  varchar
 )


 copy into customer_v1 from
 @ani_stage/Empload_20240520.csv
 on_error=continue
 ;


select * from customer_v1;

 list @ani_stage;