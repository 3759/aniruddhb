CREATE OR REPLACE DATABASE SCD_DEMO;
USE DATABASE SCD_DEMO;
CREATE OR REPLACE SCHEMA DEMO;
USE SCHEMA DEMO;


CREATE OR REPLACE TABLE CUSTOMER_STG (
  CUSTOMER_ID   STRING,
  CUSTOMER_NAME STRING,
  CITY          STRING,
  EMAIL         STRING,
  PHONE         STRING,
  UPDATED_AT    TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);


INSERT INTO CUSTOMER_STG (CUSTOMER_ID, CUSTOMER_NAME, CITY, EMAIL, PHONE) VALUES
('C001','Amit Sharma','Delhi','amit.sharma@gmail.com','9876543210'),
('C002','Neha Patel','Mumbai','neha.patel@yahoo.com','9988776655'),
('C003','Rohit Verma','Bangalore','rohit.verma@gmail.com','9811122233'),
('C004','Priya Singh','Chennai','priya.singh@outlook.com','9822233344'),
('C005','Karan Mehta','Ahmedabad','karan.mehta@gmail.com','9900112233'),
('C006','Sneha Iyer','Hyderabad','sneha.iyer@yahoo.com','9833344455'),
('C007','Vikram Rao','Kolkata','vikram.rao@gmail.com','9844455566'),
('C008','Anjali Gupta','Lucknow','anjali.gupta@outlook.com','9855566677'),
('C009','Manish Joshi','Bhopal','manish.joshi@gmail.com','9866677788'),
('C010','Tina Kapoor','Jaipur','tina.kapoor@outlook.com','9966778899'),
('C011','Suresh Nair','Kochi','suresh.nair@yahoo.com','9877788899'),
('C012','Pooja Reddy','Vizag','pooja.reddy@gmail.com','9888899900'),
('C013','Raj Malhotra','Ludhiana','raj.malhotra@gmail.com','9812345678'),
('C014','Divya Menon','Trivandrum','divya.menon@outlook.com','9899900011'),
('C015','Arjun Bansal','Chandigarh','arjun.bansal@gmail.com','9700011122'),
('C016','Meera Desai','Nagpur','meera.desai@yahoo.com','9711122233'),
('C017','Sanjay Kulkarni','Nashik','sanjay.kulkarni@gmail.com','9722233344'),
('C018','Ritu Agarwal','Kanpur','ritu.agarwal@outlook.com','9733344455'),
('C019','Deepak Yadav','Patna','deepak.yadav@gmail.com','9744455566'),
('C020','Kavita Rani','Amritsar','kavita.rani@yahoo.com','8886667771');

SELECT * FROM CUSTOMER_STG; -- should return 20 rows




CREATE OR REPLACE DYNAMIC TABLE CUSTOMER_SCD2
  LAG = '1 minute'            -- max staleness; refresh at least this often
  WAREHOUSE = 'COMPUTE_WH'    -- compute used for refreshes
  REFRESH_MODE = FULL         -- recompute whole result each refresh
  INITIALIZE = ON_CREATE      -- fill it immediately
AS
SELECT CUSTOMER_ID, CUSTOMER_NAME, CITY, EMAIL, PHONE,
  UPDATED_AT AS START_DATE,
  NVL(LEAD(UPDATED_AT) OVER (PARTITION BY CUSTOMER_ID
                             ORDER BY UPDATED_AT),
      '2999-12-31') AS END_DATE,
  CASE WHEN LEAD(UPDATED_AT) OVER (PARTITION BY CUSTOMER_ID
                                   ORDER BY UPDATED_AT) IS NULL
       THEN TRUE ELSE FALSE END AS IS_ACTIVE
FROM CUSTOMER_STG;
 
SELECT * FROM CUSTOMER_SCD2  where customer_id='C002'; -- 20 rows, all IS_ACTIVE = TRUE


INSERT INTO CUSTOMER_STG (CUSTOMER_ID, CUSTOMER_NAME, CITY, EMAIL, PHONE) VALUES
('C002','Neha Patel','Pune','neha.patel@yahoo.com','9988776655');



ALTER DYNAMIC TABLE CUSTOMER_SCD2 SUSPEND;
ALTER DYNAMIC TABLE CUSTOMER_SCD1 SUSPEND;
 
DROP DATABASE SCD_DEMO;


/*

Here is how Snowflake processes those two pieces of the query for C002, one step at a time. The staging table now holds two rows for C002: Mumbai from the first load and Pune from your new insert.

Step 1: Group the rows by customer

PARTITION BY CUSTOMER_ID puts all C002 rows in one group. The other 19 customers each form their own group and are handled separately.

Step 2: Sort each group by time

ORDER BY UPDATED_AT puts the oldest row first:

Position	CITY	UPDATED_AT
1	Mumbai	10:00:00
2	Pune	10:05:00

Step 3: Run LEAD on each row

LEAD(UPDATED_AT) copies the time from the next position into the current row:

CITY	UPDATED_AT	LEAD(UPDATED_AT)
Mumbai	10:00:00	10:05:00 (taken from the Pune row)
Pune	10:05:00	NULL (there is no position 3)

Step 4: NVL fills the END_DATE

sql
NVL(LEAD(...), '2999-12-31') AS END_DATE

NVL keeps the value if there is one, and uses 2999-12-31 if the value is NULL.

CITY	LEAD result	END_DATE
Mumbai	10:05:00	10:05:00 (kept)
Pune	NULL	2999-12-31 (replaced)

Step 5: CASE sets IS_ACTIVE

sql
CASE WHEN LEAD(...) IS NULL THEN TRUE ELSE FALSE END AS IS_ACTIVE

This is a yes/no check: "Is there no next row?"

CITY	LEAD result	Is it NULL?	IS_ACTIVE
Mumbai	10:05:00	No	FALSE
Pune	NULL	Yes	TRUE

Final output for C002

CITY	START_DATE	END_DATE	IS_ACTIVE
Mumbai	10:00:00	10:05:00	FALSE
Pune	10:05:00	2999-12-31	TRUE

LEAD is written twice in the query because each column needs its own copy. One copy feeds NVL for END_DATE, and the other feeds CASE for IS_ACTIVE. Both give the same answer, so the two columns always agree. */



CREATE OR REPLACE DYNAMIC TABLE CUSTOMER_SCD1
  LAG = '1 minute'
  WAREHOUSE = 'COMPUTE_WH'




  INSERT INTO CUSTOMER_STG (CUSTOMER_ID, CUSTOMER_NAME, CITY, EMAIL, PHONE) VALUES
('C002','Neha Patel','London','neha.patel@yahoo.com','9988776655'),
('C150','Vishal K','Noida','vishal.kaushal','9002920292029');



SELECT * FROM CUSTOMER_SCD2; -- full history
SELECT * FROM CUSTOMER_SCD1; -- latest only


AS
SELECT CUSTOMER_ID, CUSTOMER_NAME, CITY, EMAIL, PHONE, START_DATE, IS_ACTIVE
FROM CUSTOMER_SCD2
WHERE IS_ACTIVE = TRUE;
 
SELECT * FROM CUSTOMER_SCD1; 
ALTER DYNAMIC TABLE CUSTOMER_SCD2 SUSPEND;
ALTER DYNAMIC TABLE CUSTOMER_SCD1 SUSPEND;
 
DROP DATABASE SCD_DEMO;
