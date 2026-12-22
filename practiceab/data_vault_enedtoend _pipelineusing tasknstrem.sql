/////////////////////To STart


-- =====================================================================
-- 1. STAGING TABLE + STREAM (Tracks newly loaded staging rows)
-- =====================================================================
CREATE OR REPLACE TABLE STG_PASSENGER_FEED (
PASSENGER_ID VARCHAR(20),
TRAIN_NO VARCHAR(10),
PNR_NO VARCHAR(15),
FULL_NAME VARCHAR(100),
MOBILE_NO VARCHAR(15),
CITY VARCHAR(50),
LOADED_AT TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);
-- Stream captures rows inserted into STG_PASSENGER_FEED

CREATE OR REPLACE STREAM STR_STG_PASSENGER_FEED
ON TABLE STG_PASSENGER_FEED
APPEND_ONLY = TRUE;

-- =====================================================================
-- 2. VAULT TABLES (Hubs, Link, Satellite)
-- =====================================================================
CREATE OR REPLACE TABLE HUB_PASSENGER (
PASSENGER_HK VARCHAR(64),
PASSENGER_ID VARCHAR(20),
LOAD_DTS TIMESTAMP_NTZ,
RSRC VARCHAR(30)
);
CREATE OR REPLACE TABLE HUB_TRAIN (
TRAIN_HK VARCHAR(64),
TRAIN_NO VARCHAR(10),
LOAD_DTS TIMESTAMP_NTZ,
RSRC VARCHAR(30)
);
CREATE OR REPLACE TABLE LNK_BOOKING (
BOOKING_HK VARCHAR(64),
PASSENGER_HK VARCHAR(64),
TRAIN_HK VARCHAR(64),
PNR_NO VARCHAR(15),
LOAD_DTS TIMESTAMP_NTZ,
RSRC VARCHAR(30)
);
CREATE OR REPLACE TABLE SAT_PASSENGER_INFO (
PASSENGER_HK VARCHAR(64),
LOAD_DTS TIMESTAMP_NTZ,
HASH_DIFF VARCHAR(64),
FULL_NAME VARCHAR(100),
MOBILE_NO VARCHAR(15),
CITY VARCHAR(50),
RSRC VARCHAR(30)
);

-- =====================================================================
-- 3. SCHEDULED TASK 1 (ROOT): Load new files from Stage into Staging
-- =====================================================================
-- Note: By default, COPY INTO skips files already loaded into the same table
-- within the load metadata retention window.
CREATE OR REPLACE TASK TSK_LOAD_STG_FROM_STAGE
  WAREHOUSE = COMPUTE_WH
  SCHEDULE = 'USING CRON 0 2 * * * Asia/Kolkata'
AS
COPY INTO STG_PASSENGER_FEED (PASSENGER_ID, TRAIN_NO, PNR_NO, FULL_NAME, MOBILE_NO, CITY)
FROM (
  SELECT
    $1::VARCHAR,
    $2::VARCHAR,
    $3::VARCHAR,
    $4::VARCHAR,
    $5::VARCHAR,
    $6::VARCHAR
  FROM @STAGE_DATA
)
FILE_FORMAT = (FORMAT_NAME = 'csv_t')
PATTERN = '.*passenger_feed.*\\.csv';

-- =====================================================================
-- 4. SCHEDULED TASK 2 (CHILD): Stream-driven Vault Load
-- =====================================================================
CREATE OR REPLACE TASK TSK_LOAD_PASSENGER_VAULT
  WAREHOUSE = COMPUTE_WH
  AFTER TSK_LOAD_STG_FROM_STAGE                        -- runs only after the staging load task finishes
  WHEN SYSTEM$STREAM_HAS_DATA('STR_STG_PASSENGER_FEED') -- runs only if the stream has new rows
AS
EXECUTE IMMEDIATE
$$
BEGIN
  BEGIN TRANSACTION;  -- all 4 steps succeed together or none are saved

  -- ============================================================
  -- 4A. HUB: PASSENGER
  -- What it does: keeps one row per unique passenger ID.
  -- Adds a passenger only if we have not seen that ID before.
  -- ============================================================
  INSERT INTO HUB_PASSENGER (PASSENGER_HK, PASSENGER_ID, LOAD_DTS, RSRC)
  SELECT DISTINCT                                       -- DISTINCT: same passenger twice in a batch = one row
    SHA2(UPPER(TRIM(s.PASSENGER_ID)), 256),             -- unique hash key made from the passenger ID
    UPPER(TRIM(s.PASSENGER_ID)),                        -- clean ID: remove spaces, make capital letters
    CURRENT_TIMESTAMP(),                                -- when this row was loaded
    'TASK_STREAM_IRCTC'                                 -- where the data came from
  FROM STR_STG_PASSENGER_FEED s
  WHERE s.METADATA$ACTION = 'INSERT'                    -- only new rows, ignore deleted ones
    AND s.PASSENGER_ID IS NOT NULL                      -- skip rows with no passenger ID
    AND NOT EXISTS (                                    -- skip passengers already in the hub
      SELECT 1 FROM HUB_PASSENGER h
      WHERE h.PASSENGER_HK = SHA2(UPPER(TRIM(s.PASSENGER_ID)), 256)
    );

  -- ============================================================
  -- 4B. HUB: TRAIN
  -- What it does: keeps one row per unique train number.
  -- Adds a train only if it is not already in the hub.
  -- ============================================================
  INSERT INTO HUB_TRAIN (TRAIN_HK, TRAIN_NO, LOAD_DTS, RSRC)
  SELECT DISTINCT                                       -- one row per train, even if many passengers are on it
    SHA2(UPPER(TRIM(s.TRAIN_NO)), 256),                 -- unique hash key made from the train number
    UPPER(TRIM(s.TRAIN_NO)),                            -- clean train number
    CURRENT_TIMESTAMP(),                                -- load time
    'TASK_STREAM_IRCTC'                                 -- source name
  FROM STR_STG_PASSENGER_FEED s
  WHERE s.METADATA$ACTION = 'INSERT'                    -- only new rows
    AND s.TRAIN_NO IS NOT NULL                          -- skip rows with no train number
    AND NOT EXISTS (                                    -- skip trains already in the hub
      SELECT 1 FROM HUB_TRAIN t
      WHERE t.TRAIN_HK = SHA2(UPPER(TRIM(s.TRAIN_NO)), 256)
    );

  -- ============================================================
  -- 4C. LINK: BOOKING
  -- What it does: records which passenger booked which train
  -- with which PNR. It connects the two hubs together.
  -- ============================================================
  INSERT INTO LNK_BOOKING (BOOKING_HK, PASSENGER_HK, TRAIN_HK, PNR_NO, LOAD_DTS, RSRC)
  SELECT DISTINCT
    SHA2(CONCAT_WS('|', UPPER(TRIM(s.PASSENGER_ID)), UPPER(TRIM(s.TRAIN_NO)), UPPER(TRIM(s.PNR_NO))), 256), -- unique ID of this booking (passenger + train + PNR)
    SHA2(UPPER(TRIM(s.PASSENGER_ID)), 256),             -- points to the passenger in HUB_PASSENGER
    SHA2(UPPER(TRIM(s.TRAIN_NO)), 256),                 -- points to the train in HUB_TRAIN
    UPPER(TRIM(s.PNR_NO)),                              -- PNR number of the booking
    CURRENT_TIMESTAMP(),                                -- load time
    'TASK_STREAM_IRCTC'                                 -- source name
  FROM STR_STG_PASSENGER_FEED s
  WHERE s.METADATA$ACTION = 'INSERT'                    -- only new rows
    AND s.PASSENGER_ID IS NOT NULL                      -- need a passenger
    AND s.TRAIN_NO IS NOT NULL                          -- need a train
    AND NOT EXISTS (                                    -- never insert the same booking twice
      SELECT 1 FROM LNK_BOOKING l
      WHERE l.BOOKING_HK = SHA2(CONCAT_WS('|', UPPER(TRIM(s.PASSENGER_ID)), UPPER(TRIM(s.TRAIN_NO)), UPPER(TRIM(s.PNR_NO))), 256)
    );

  -- ============================================================
  -- 4D. SATELLITE: PASSENGER INFO
  -- What it does: stores passenger details (name, mobile, city)
  -- with history. A new row is added only when something changed.
  -- ============================================================
  INSERT INTO SAT_PASSENGER_INFO (
    PASSENGER_HK, LOAD_DTS, HASH_DIFF, FULL_NAME, MOBILE_NO, CITY, RSRC
  )
  WITH src AS (                                         -- "src" = the new data coming in
    SELECT
      SHA2(UPPER(TRIM(PASSENGER_ID)), 256) AS PASSENGER_HK, -- key of the passenger
      SHA2(CONCAT_WS('|',                               -- HASH_DIFF = a fingerprint of name + mobile + city
        COALESCE(TRIM(FULL_NAME), ''),                  -- empty text instead of NULL so the hash works
        COALESCE(TRIM(MOBILE_NO), ''),
        COALESCE(TRIM(CITY), '')
      ), 256) AS HASH_DIFF,
      TRIM(FULL_NAME) AS FULL_NAME,
      TRIM(MOBILE_NO) AS MOBILE_NO,
      TRIM(CITY) AS CITY
    FROM STR_STG_PASSENGER_FEED
    WHERE METADATA$ACTION = 'INSERT'                    -- only new rows
      AND PASSENGER_ID IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (                         -- if a passenger appears twice in this batch,
      PARTITION BY UPPER(TRIM(PASSENGER_ID)) ORDER BY LOADED_AT DESC  -- keep only the latest row
    ) = 1
  ),
  cur AS (                                              -- "cur" = what is already saved in the satellite
    SELECT PASSENGER_HK, HASH_DIFF
    FROM SAT_PASSENGER_INFO
    QUALIFY ROW_NUMBER() OVER (PARTITION BY PASSENGER_HK ORDER BY LOAD_DTS DESC) = 1  -- latest saved row per passenger
  )
  SELECT
    src.PASSENGER_HK,
    CURRENT_TIMESTAMP(),                                -- load time
    src.HASH_DIFF,
    src.FULL_NAME,
    src.MOBILE_NO,
    src.CITY,
    'TASK_STREAM_IRCTC'                                 -- source name
  FROM src
  LEFT JOIN cur ON cur.PASSENGER_HK = src.PASSENGER_HK  -- match new data with saved data
  WHERE cur.HASH_DIFF IS NULL                           -- passenger is new: insert
     OR cur.HASH_DIFF <> src.HASH_DIFF;                 -- details changed: insert a new history row

  COMMIT;                                               -- save everything

EXCEPTION
  WHEN OTHER THEN
    ROLLBACK;                                           -- if any step fails, undo all steps
    RAISE;                                              -- show the error in task history
END;
$$;



-- Staging and stream
SELECT * FROM STG_PASSENGER_FEED;
SELECT * FROM STR_STG_PASSENGER_FEED;   -- stream: empty once the vault task has consumed it

-- Data Vault tables
SELECT * FROM HUB_PASSENGER;
SELECT * FROM HUB_TRAIN;
SELECT * FROM LNK_BOOKING;
SELECT * FROM SAT_PASSENGER_INFO;

-- =====================================================================
-- 5. START THE TASK CHAIN (Resume child first, root task last)
-- =====================================================================
ALTER TASK TSK_LOAD_PASSENGER_VAULT RESUME;--1 child
ALTER TASK TSK_LOAD_STG_FROM_STAGE RESUME;--2 root
-- Optional manual test run:
-- EXECUTE TASK TSK_LOAD_STG_FROM_STAGE;



show TASKS;




EXECUTE TASK TSK_LOAD_STG_FROM_STAGE;             -- test run now
 
ALTER TASK TSK_LOAD_STG_FROM_STAGE SUSPEND;       -- stop the whole chain  before placing file



--10


SHOW TASKS; -- state = started?
 
SELECT name, state, error_message, scheduled_time
FROM TABLE(INFORMATION_SCHEMA.TASK_HISTORY())
ORDER BY scheduled_time DESC;