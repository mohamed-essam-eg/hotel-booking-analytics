/* ============================================================================
   05_reload_reset.sql
   Project : Hotel Booking and Hospitality Analytics (Idea 6)
   Purpose : Make the package repeatable. This script holds the cleanup that
             runs BEFORE every load, so running the package twice produces the
             same database twice instead of double the rows.
   Run     : Fifth script. It only needs to run once to create the procedures;
             the procedures themselves are called by the SSIS package on every
             execution.

   THE DUPLICATE RULE, STATED IN ONE PLACE
   ---------------------------------------
   Duplicates in this project come from three different places, and each has
   its own fix:

   1. Exact duplicate rows inside the source file.
      Measured: 31,994 duplicate rows in 119,390.
      Rule: remove, keep the first occurrence. Applied by
      stg.usp_RemoveExactDuplicates. Reason: the file has no booking id, so
      two identical rows cannot be distinguished from a genuine second booking
      by the same guest for the same stay, but keeping them multiplies revenue
      and booking counts by up to 180x for the worst group. Removing them is
      the conservative choice
      and it is stated openly rather than hidden.

   2. Duplicate rows caused by rerunning the package.
      Rule: the fact table is cleared and rebuilt from staging on every run,
      and BookingHash is UNIQUE. Applied by dw.usp_PrepareReload plus the
      constraint UQ_FactBookings_BookingHash. Reason: the load is a full
      refresh of an 87k-row fact table, which takes seconds, so a full refresh
      is simpler and safer than an incremental load, and the unique constraint
      means a mistake cannot pass silently.

   3. Duplicate dimension members caused by rerunning the dimension load.
      Rule: dimensions are conformed reference data and are maintained by
      upsert on their natural code, so a rerun adds nothing. Applied by the
      Lookup in the dimension data flow plus the UNIQUE index on each code
      column.
   ========================================================================== */

USE HotelBookingDW;
GO


/* ============================================================================
   5.1  PREPARE A RELOAD  (called by the package, first Execute SQL Task)
   --------------------------------------------------------------------------
   - Empties staging so the flat file load starts from zero.
   - Empties the fact table so the rebuild cannot duplicate a booking.
   - Empties the error table for this run only, so a rerun of the same run
     does not accumulate the same rejections twice.
   - Leaves dimensions alone: they are reference data, upserted separately.
   - Leaves audit.EtlAudit alone: the run history is the evidence, it must
     survive.
   ========================================================================== */
CREATE OR ALTER PROCEDURE dw.usp_PrepareReload
    @RunId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    /* 1. Staging. TRUNCATE is used because nothing references this table. */
    IF OBJECT_ID('stg.HotelBookingsRaw','U') IS NOT NULL
        TRUNCATE TABLE stg.HotelBookingsRaw;

    /* 2. Fact. DELETE, not TRUNCATE: the fact table is the parent of no FK,
       but DELETE keeps the script safe if the team adds one later, and it
       leaves the IDENTITY seed running so BookingKey keeps growing across
       runs, which makes the audit trail easier to read. */
    DELETE FROM dw.FactBookings;

    /* 3. Error table for this run. */
    IF @RunId IS NOT NULL
        DELETE FROM audit.RejectedBookings WHERE RunId = @RunId;

    SELECT
        (SELECT COUNT(*) FROM stg.HotelBookingsRaw)   AS StagingRowsAfterReset,
        (SELECT COUNT(*) FROM dw.FactBookings)        AS FactRowsAfterReset,
        (SELECT COUNT(*) FROM audit.RejectedBookings) AS RejectRowsAfterReset;
END;
GO


/* ============================================================================
   5.2  CLEAR THE STAGING TABLE ON ITS OWN
   Useful when only the extract step needs to be rerun.
   ========================================================================== */
CREATE OR ALTER PROCEDURE stg.usp_ClearStaging
AS
BEGIN
    SET NOCOUNT ON;
    TRUNCATE TABLE stg.HotelBookingsRaw;
    SELECT COUNT(*) AS StagingRowsAfterReset FROM stg.HotelBookingsRaw;
END;
GO


/* ============================================================================
   5.3  HARD RESET  (manual, not called by the package)
   --------------------------------------------------------------------------
   Puts the database back to the state right after 03_create_dw.sql: fact and
   error tables empty, dimensions holding only their Unknown member, staging
   empty. Audit history is kept unless @ClearAudit = 1.

   Use this before a demo so the run starts from a known-empty database.
   ========================================================================== */
CREATE OR ALTER PROCEDURE dw.usp_HardReset
    @ClearAudit BIT = 0
AS
BEGIN
    SET NOCOUNT ON;

    /* Children first, then parents: the foreign keys require this order. */
    DELETE FROM dw.FactBookings;
    DELETE FROM audit.RejectedBookings;
    TRUNCATE TABLE stg.HotelBookingsRaw;

    /* Reset every dimension to its Unknown member only. The reference seeds
       from 03_create_dw.sql are inserted again by re-running the dimension
       data flow of the package (or by re-running 03). */
    DELETE FROM dw.DimHotel                WHERE IsUnknown = 0;
    DELETE FROM dw.DimRoomType             WHERE IsUnknown = 0;
    DELETE FROM dw.DimMarketSegment        WHERE IsUnknown = 0;
    DELETE FROM dw.DimDistributionChannel  WHERE IsUnknown = 0;
    DELETE FROM dw.DimCustomerType         WHERE IsUnknown = 0;
    DELETE FROM dw.DimMealPlan             WHERE IsUnknown = 0;
    DELETE FROM dw.DimDepositType          WHERE IsUnknown = 0;
    DELETE FROM dw.DimCountry              WHERE IsUnknown = 0;
    DELETE FROM dw.DimDate                 WHERE DateKey  <> 0;

    IF @ClearAudit = 1
    BEGIN
        DELETE FROM audit.EtlAudit;
        DBCC CHECKIDENT ('audit.EtlAudit', RESEED, 0);
    END;

    SELECT
        (SELECT COUNT(*) FROM dw.FactBookings)        AS FactRows,
        (SELECT COUNT(*) FROM audit.RejectedBookings) AS RejectRows,
        (SELECT COUNT(*) FROM stg.HotelBookingsRaw)   AS StagingRows,
        (SELECT COUNT(*) FROM dw.DimCountry)          AS DimCountryMembers,
        (SELECT COUNT(*) FROM dw.DimDate)             AS DimDateMembers;
END;
GO


/* ============================================================================
   5.4  MANUAL RERUN RECIPE (no SSIS needed)
   --------------------------------------------------------------------------
   If the package is not available during the demo, this reproduces the same
   result from the scripts alone. Run it top to bottom.

       EXEC dw.usp_PrepareReload;             -- 1. empty staging + fact
       -- 2. load data/hotel_bookings.csv into stg.HotelBookingsRaw with the
       --    Import Flat File wizard (32 columns, comma delimiter, first row
       --    has column names). Add RunId = 1 and LoadedAt = SYSDATETIME().
       EXEC stg.usp_RemoveExactDuplicates @RowsRemoved = NULL;
       -- 3. re-run the dimension data flow, or re-run 03_create_dw.sql
       -- 4. re-run the fact data flow, or use the reject + insert statements
       --    documented in docs/SSIS_Build_Guide.md, step 12.
   -------------------------------------------------------------------------- */

PRINT '05_reload_reset.sql completed: dw.usp_PrepareReload, stg.usp_ClearStaging and dw.usp_HardReset are ready.';
GO
