/* ============================================================================
   02_create_staging.sql
   Project : Hotel Booking and Hospitality Analytics (Idea 6)
   Purpose : Create the staging table that receives hotel_bookings.csv exactly
             as it arrives from the flat file.

   WHY EVERY COLUMN IS NVARCHAR
   ----------------------------
   A staging table is not allowed to make a judgement. If a column were typed
   INT and the source delivered an empty string or a stray space, the OLE DB
   Destination would fail the whole package and the bad row would never be
   visible for inspection. Storing everything as NVARCHAR means the load
   cannot fail on a type, and every conversion happens later, in a step that
   is allowed to route the bad row to the error table.

   Source file: hotel_bookings.csv
     - 119,390 data rows + 1 header row
     - 32 columns, comma separated, no text qualifiers used in the file,
       no BOM
     - Empty field = missing value (SQL Server receives NULL)

   BookingHash
   -----------
   The dataset has NO booking identifier. There is no column that says "this
   is booking 12345". That is the single most important design fact about
   this source, and it drives the duplicate rule:

     - A row that is identical to another row in all 32 columns cannot be
       told apart from a genuine second booking by the same guest for the
       same stay, because the file carries no id.
     - Measured on the real file: 119,390 rows contain 31,994 exact duplicate
       rows beyond the first occurrence, leaving 87,396 distinct rows. 8,171
       distinct bookings appear more than once, and the largest duplicate
       group holds 180 identical rows.
     - Decision: remove exact duplicates, keep the first occurrence. The rule
       is applied once, in staging, by stg.usp_RemoveExactDuplicates and by
       the SSIS Execute SQL Task "SQL - Remove Exact Duplicate Rows". Reason:
       keeping them would multiply revenue and booking counts by up to 180x
       for the worst group while adding no information.
     - BookingHash is the deterministic natural key that makes this possible
       and that makes the fact table safe to reload.
   ========================================================================== */

USE HotelBookingDW;
GO

IF OBJECT_ID('stg.HotelBookingsRaw','U') IS NOT NULL
    DROP TABLE stg.HotelBookingsRaw;
GO

CREATE TABLE stg.HotelBookingsRaw
(
    /* Technical key. Exists only so a single row can be pointed at during
       inspection; it has no business meaning. */
    StagingRowId            BIGINT IDENTITY(1,1) NOT NULL
        CONSTRAINT PK_stg_HotelBookingsRaw PRIMARY KEY CLUSTERED,

    /* ---- The 32 source columns, in the exact order of the CSV header ---- */
    hotel                          NVARCHAR(50)  NULL,   --  1
    is_canceled                    NVARCHAR(5)  NULL,   --  2
    lead_time                      NVARCHAR(10)  NULL,   --  3
    arrival_date_year              NVARCHAR(10)  NULL,   --  4
    arrival_date_month             NVARCHAR(20)  NULL,   --  5
    arrival_date_week_number       NVARCHAR(10)  NULL,   --  6
    arrival_date_day_of_month      NVARCHAR(10)  NULL,   --  7
    stays_in_weekend_nights        NVARCHAR(10)  NULL,   --  8
    stays_in_week_nights           NVARCHAR(10)  NULL,   --  9
    adults                         NVARCHAR(10)  NULL,   -- 10
    children                       NVARCHAR(10)  NULL,   -- 11
    babies                         NVARCHAR(10)  NULL,   -- 12
    meal                           NVARCHAR(20)  NULL,   -- 13
    country                        NVARCHAR(10)  NULL,   -- 14
    market_segment                 NVARCHAR(50)  NULL,   -- 15
    distribution_channel           NVARCHAR(50)  NULL,   -- 16
    is_repeated_guest              NVARCHAR(5)  NULL,   -- 17
    previous_cancellations         NVARCHAR(10)  NULL,   -- 18
    previous_bookings_not_canceled NVARCHAR(10)  NULL,   -- 19
    reserved_room_type             NVARCHAR(10)  NULL,   -- 20
    assigned_room_type             NVARCHAR(10)  NULL,   -- 21
    booking_changes                NVARCHAR(10)  NULL,   -- 22
    deposit_type                   NVARCHAR(50)  NULL,   -- 23
    agent                          NVARCHAR(10)  NULL,   -- 24
    company                        NVARCHAR(10)  NULL,   -- 25
    days_in_waiting_list           NVARCHAR(10)  NULL,   -- 26
    customer_type                  NVARCHAR(50)  NULL,   -- 27
    adr                            NVARCHAR(20)  NULL,   -- 28
    required_car_parking_spaces    NVARCHAR(10)  NULL,   -- 29
    total_of_special_requests      NVARCHAR(10)  NULL,   -- 30
    reservation_status             NVARCHAR(20)  NULL,   -- 31
    reservation_status_date        NVARCHAR(20)  NULL,   -- 32

    /* ---- Load metadata, added by the SSIS Derived Column ---- */
    RunId                   INT             NOT NULL,   -- audit.EtlAudit.RunId
    LoadedAt                DATETIME2(0)    NOT NULL
        CONSTRAINT DF_stg_HotelBookingsRaw_LoadedAt DEFAULT (SYSDATETIME()),

    /* ---- Deterministic natural key: SHA-256 over all 32 source columns ----
       NULL and empty string are treated the same, which matches the flat file
       connection manager (it maps an empty field to NULL). */
    BookingHash AS CONVERT(CHAR(64), HASHBYTES('SHA2_256',
        ISNULL(hotel,'')
        + '|' + ISNULL(is_canceled,'')
        + '|' + ISNULL(lead_time,'')
        + '|' + ISNULL(arrival_date_year,'')
        + '|' + ISNULL(arrival_date_month,'')
        + '|' + ISNULL(arrival_date_week_number,'')
        + '|' + ISNULL(arrival_date_day_of_month,'')
        + '|' + ISNULL(stays_in_weekend_nights,'')
        + '|' + ISNULL(stays_in_week_nights,'')
        + '|' + ISNULL(adults,'')
        + '|' + ISNULL(children,'')
        + '|' + ISNULL(babies,'')
        + '|' + ISNULL(meal,'')
        + '|' + ISNULL(country,'')
        + '|' + ISNULL(market_segment,'')
        + '|' + ISNULL(distribution_channel,'')
        + '|' + ISNULL(is_repeated_guest,'')
        + '|' + ISNULL(previous_cancellations,'')
        + '|' + ISNULL(previous_bookings_not_canceled,'')
        + '|' + ISNULL(reserved_room_type,'')
        + '|' + ISNULL(assigned_room_type,'')
        + '|' + ISNULL(booking_changes,'')
        + '|' + ISNULL(deposit_type,'')
        + '|' + ISNULL(agent,'')
        + '|' + ISNULL(company,'')
        + '|' + ISNULL(days_in_waiting_list,'')
        + '|' + ISNULL(customer_type,'')
        + '|' + ISNULL(adr,'')
        + '|' + ISNULL(required_car_parking_spaces,'')
        + '|' + ISNULL(total_of_special_requests,'')
        + '|' + ISNULL(reservation_status,'')
        + '|' + ISNULL(reservation_status_date,'')
    ), 2) PERSISTED
);
GO

/* Supporting indexes. The hash index is what makes the dedupe step cheap and
   what proves the dedupe worked (a non-unique index here on purpose: staging
   is allowed to hold the duplicates until the dedupe step removes them). */
CREATE NONCLUSTERED INDEX IX_stg_HotelBookingsRaw_BookingHash
    ON stg.HotelBookingsRaw (BookingHash);
GO

CREATE NONCLUSTERED INDEX IX_stg_HotelBookingsRaw_Hotel_Arrival
    ON stg.HotelBookingsRaw (hotel, arrival_date_year, arrival_date_month, arrival_date_day_of_month);
GO

/* ----------------------------------------------------------------------------
   A helper view the validation script uses: one row per distinct booking with
   the duplicate count preserved, so the duplicate rule is visible in a query
   instead of only in prose.
   -------------------------------------------------------------------------- */
CREATE OR ALTER VIEW stg.vw_DuplicateBookings
AS
SELECT
    BookingHash,
    COUNT(*)              AS Occurrences,
    MIN(StagingRowId)     AS FirstStagingRowId,
    MIN(hotel)            AS hotel,
    MIN(arrival_date_year)         AS arrival_date_year,
    MIN(arrival_date_month)        AS arrival_date_month,
    MIN(arrival_date_day_of_month) AS arrival_date_day_of_month,
    MIN(adr)              AS adr
FROM stg.HotelBookingsRaw
GROUP BY BookingHash
HAVING COUNT(*) > 1;
GO

PRINT '02_create_staging.sql completed: stg.HotelBookingsRaw created with 32 NVARCHAR source columns plus BookingHash.';
GO

/* ============================================================================
   2.x  STAGING MAINTENANCE: remove exact duplicate rows
   Called by the SSIS Execute SQL Task "SQL - Remove Exact Duplicate Rows".
   Keeping the rule in one procedure means the package and the manual rerun
   apply exactly the same rule.

   The procedure returns the number of rows removed so the package can store it
   in the audit table. It keeps the lowest StagingRowId in each duplicate group
   (the first occurrence in file order) and deletes the rest.
   ========================================================================== */
CREATE OR ALTER PROCEDURE stg.usp_RemoveExactDuplicates
    @RowsRemoved INT = 0 OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH Ranked AS
    (
        SELECT StagingRowId,
               ROW_NUMBER() OVER (PARTITION BY BookingHash ORDER BY StagingRowId) AS rn
        FROM stg.HotelBookingsRaw
    )
    DELETE FROM Ranked WHERE rn > 1;

    SET @RowsRemoved = @@ROWCOUNT;
END;
GO
