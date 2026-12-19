/* ============================================================================
   04_views_and_validation.sql
   Project : Hotel Booking and Hospitality Analytics (Idea 6)
   Purpose : (a) the reporting view Power BI sits on top of, and
             (b) the validation queries the brief asks for.
   Run     : Fourth script, after 03_create_dw.sql.

   HOW TO USE THE VALIDATION SECTION
   ---------------------------------
   Every query has an EXPECTED value in its header. Those expected values were
   measured on the real source file, so during the demo the team can show the
   number matching instead of saying "it looks right". If a number differs,
   the note under the query says what probably broke.
   ========================================================================== */

USE HotelBookingDW;
GO
SET DATEFIRST 1;
GO


/* ============================================================================
   4.1  REPORTING VIEW
   One wide, already-joined, already-named row per booking. Power BI imports
   the fact and dimension tables directly; this view exists for SQL-side
   analysis, for spot-checking a measure, and for the team's own exploration.
   ========================================================================== */
CREATE OR ALTER VIEW dw.vw_BookingAnalysis
AS
SELECT
    /* keys */
    f.BookingKey,
    f.BookingHash,

    /* hotel */
    h.HotelCode,
    h.HotelName,
    h.City,
    h.AssumedRoomCapacity,

    /* arrival date */
    da.FullDate            AS ArrivalDate,
    da.[Year]              AS ArrivalYear,
    da.[Quarter]           AS ArrivalQuarter,
    da.YearMonth           AS ArrivalYearMonth,
    da.MonthNumber         AS ArrivalMonthNumber,
    da.MonthName           AS ArrivalMonthName,
    da.WeekOfYear          AS ArrivalWeek,
    da.DayName             AS ArrivalDayName,
    da.IsWeekend           AS ArrivalIsWeekend,

    /* status date (when the booking was cancelled, checked out, or marked no-show) */
    ds.FullDate            AS StatusDate,
    ds.YearMonth           AS StatusYearMonth,

    /* room */
    rtres.RoomCode         AS ReservedRoomCode,
    rtres.RoomName         AS ReservedRoomName,
    rtasg.RoomCode         AS AssignedRoomCode,
    rtasg.RoomName         AS AssignedRoomName,
    f.IsRoomTypeChanged,

    /* guest origin */
    c.CountryCode,
    c.CountryName,
    c.Region               AS CountryRegion,
    c.SubRegion            AS CountrySubRegion,
    c.IsUnknown            AS CountryIsUnknown,

    /* booking characteristics */
    ms.SegmentName         AS MarketSegment,
    ms.SegmentGroup        AS MarketSegmentGroup,
    dc.ChannelName         AS DistributionChannel,
    dc.IsDirect            AS IsDirectBooking,
    ct.CustomerTypeName    AS CustomerType,
    mp.MealName            AS MealPlan,
    dt.DepositTypeName     AS DepositType,
    dt.IsNonRefundable,

    /* degenerate */
    f.AgentId,
    f.CompanyId,
    f.ReservationStatus,

    /* measures */
    f.LeadTimeDays,
    f.WeekendNights,
    f.WeekNights,
    f.TotalNights,
    f.Adults,
    f.Children,
    f.Babies,
    f.TotalGuests,
    f.Adr,
    f.Revenue,
    f.IsCanceled,
    f.IsNoShow,
    f.IsCheckedOut,
    f.IsRepeatedGuest,
    f.PreviousCancellations,
    f.BookingChanges,
    f.DaysInWaitingList,
    f.RequiredCarParkingSpaces,
    f.TotalSpecialRequests,
    f.IsAdrOutlier,
    f.RunId
FROM dw.FactBookings f
    INNER JOIN dw.DimHotel              h     ON h.HotelKey        = f.HotelKey
    INNER JOIN dw.DimDate               da    ON da.DateKey        = f.ArrivalDateKey
    INNER JOIN dw.DimDate               ds    ON ds.DateKey        = f.StatusDateKey
    INNER JOIN dw.DimRoomType           rtres ON rtres.RoomTypeKey = f.ReservedRoomTypeKey
    INNER JOIN dw.DimRoomType           rtasg ON rtasg.RoomTypeKey = f.AssignedRoomTypeKey
    INNER JOIN dw.DimCountry            c     ON c.CountryKey      = f.CountryKey
    INNER JOIN dw.DimMarketSegment      ms    ON ms.MarketSegmentKey = f.MarketSegmentKey
    INNER JOIN dw.DimDistributionChannel dc   ON dc.ChannelKey     = f.ChannelKey
    INNER JOIN dw.DimCustomerType       ct    ON ct.CustomerTypeKey = f.CustomerTypeKey
    INNER JOIN dw.DimMealPlan           mp    ON mp.MealPlanKey    = f.MealPlanKey
    INNER JOIN dw.DimDepositType        dt    ON dt.DepositTypeKey = f.DepositTypeKey;
GO


/* ============================================================================
   4.2  VALIDATION QUERIES
   ========================================================================== */

/* ---------------------------------------------------------------------------
   V1  ROW COUNTS: did the pipeline move the right number of rows?
   EXPECTED (measured on the real file):
       Staging after load            119,390
       Duplicates removed             31,994
       Staging after dedupe           87,396
       Rejected (all rules)              759
       FactBookings                   86,637
   If staging is not 119,390 the flat file connection manager is misreading
   the delimiter or the header row. If the fact count is lower than
   staging-after-dedupe minus rejected, rows were dropped between the
   Conditional Split and the destination.
   -------------------------------------------------------------------------- */
SELECT 'Staging rows loaded'        AS Check_, COUNT(*) AS Actual, 119390 AS Expected FROM stg.HotelBookingsRaw
UNION ALL
SELECT 'Distinct bookings in staging', COUNT(DISTINCT BookingHash), 87396 FROM stg.HotelBookingsRaw
UNION ALL
SELECT 'FactBookings rows',           COUNT(*), 86637 FROM dw.FactBookings
UNION ALL
SELECT 'RejectedBookings rows',       COUNT(*), 759  FROM audit.RejectedBookings;
GO

/* ---------------------------------------------------------------------------
   V2  DUPLICATE KEYS IN THE FACT TABLE
   EXPECTED: 0 rows. The UNIQUE constraint on BookingHash makes this
   impossible, so this query is the proof the constraint is doing its job.
   -------------------------------------------------------------------------- */
SELECT BookingHash, COUNT(*) AS Occurrences
FROM dw.FactBookings
GROUP BY BookingHash
HAVING COUNT(*) > 1;
GO

/* ---------------------------------------------------------------------------
   V3  DUPLICATES STILL SITTING IN STAGING
   EXPECTED: 0 rows. If rows appear, the dedupe Execute SQL Task did not run,
   or ran before the load finished.
   -------------------------------------------------------------------------- */
SELECT COUNT(*) AS DuplicateGroups FROM stg.vw_DuplicateBookings;
GO

/* ---------------------------------------------------------------------------
   V4  REJECTED RECORDS BY REASON
   EXPECTED:
       INVALID_BOOKING   758
       ADR_OUTLIER         1
   Every rejected row must be explainable by a rule. If a reason is missing
   from this list, that rule found nothing, which is also information.
   -------------------------------------------------------------------------- */
SELECT RejectReason,
       COUNT(*)                AS Rows,
       MIN(RejectDetail)       AS ExampleDetail
FROM audit.RejectedBookings
GROUP BY RejectReason
ORDER BY Rows DESC;
GO

/* ---------------------------------------------------------------------------
   V5  FACT-TO-DIMENSION ORPHAN CHECK (the important one)
   EXPECTED: every count is 0. A number above 0 means a booking points at a
   dimension key that does not exist, which the foreign keys also prevent.
   -------------------------------------------------------------------------- */
SELECT
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimHotel              d WHERE d.HotelKey        = f.HotelKey))            AS Orphan_Hotel,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimDate               d WHERE d.DateKey         = f.ArrivalDateKey))      AS Orphan_ArrivalDate,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimDate               d WHERE d.DateKey         = f.StatusDateKey))       AS Orphan_StatusDate,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimRoomType           d WHERE d.RoomTypeKey     = f.ReservedRoomTypeKey)) AS Orphan_RoomReserved,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimRoomType           d WHERE d.RoomTypeKey     = f.AssignedRoomTypeKey)) AS Orphan_RoomAssigned,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimCountry            d WHERE d.CountryKey      = f.CountryKey))          AS Orphan_Country,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimMarketSegment      d WHERE d.MarketSegmentKey = f.MarketSegmentKey))   AS Orphan_Segment,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimDistributionChannel d WHERE d.ChannelKey      = f.ChannelKey))          AS Orphan_Channel,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimCustomerType       d WHERE d.CustomerTypeKey = f.CustomerTypeKey))     AS Orphan_CustomerType,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimMealPlan           d WHERE d.MealPlanKey     = f.MealPlanKey))         AS Orphan_MealPlan,
    (SELECT COUNT(*) FROM dw.FactBookings f WHERE NOT EXISTS (SELECT 1 FROM dw.DimDepositType        d WHERE d.DepositTypeKey  = f.DepositTypeKey))      AS Orphan_DepositType;
GO

/* ---------------------------------------------------------------------------
   V6  NULL CHECKS ON THE FACT TABLE
   EXPECTED: 0 for every column below. These are the columns a measure cannot
   work without, so a NULL here would quietly break any total built on it.
   -------------------------------------------------------------------------- */
SELECT
    SUM(CASE WHEN HotelKey            IS NULL THEN 1 ELSE 0 END) AS Null_HotelKey,
    SUM(CASE WHEN ArrivalDateKey      IS NULL THEN 1 ELSE 0 END) AS Null_ArrivalDateKey,
    SUM(CASE WHEN StatusDateKey       IS NULL THEN 1 ELSE 0 END) AS Null_StatusDateKey,
    SUM(CASE WHEN CountryKey          IS NULL THEN 1 ELSE 0 END) AS Null_CountryKey,
    SUM(CASE WHEN Adr                 IS NULL THEN 1 ELSE 0 END) AS Null_Adr,
    SUM(CASE WHEN Revenue             IS NULL THEN 1 ELSE 0 END) AS Null_Revenue,
    SUM(CASE WHEN TotalNights         IS NULL THEN 1 ELSE 0 END) AS Null_TotalNights,
    SUM(CASE WHEN TotalGuests         IS NULL THEN 1 ELSE 0 END) AS Null_TotalGuests,
    SUM(CASE WHEN ReservationStatus   IS NULL THEN 1 ELSE 0 END) AS Null_ReservationStatus
FROM dw.FactBookings;
GO

/* ---------------------------------------------------------------------------
   V7  UNKNOWN MEMBER USAGE
   EXPECTED:
       Country  Unknown  = 442   (country is empty in the source for these)
       MealPlan Unknown  = 485   (source value 'Undefined')
       MarketSegment Unknown = 2 (source value 'Undefined')
       Channel  Unknown  = 5     (source value 'Undefined')
       Hotel / RoomType / CustomerType / DepositType = 0
   These rows were NOT thrown away. They are in the fact table, attributed to
   Unknown, which is the documented rule. This query is how the team proves it.
   -------------------------------------------------------------------------- */
SELECT 'Hotel' AS Dimension, COUNT(*) AS UnknownRows FROM dw.FactBookings WHERE HotelKey = 0
UNION ALL SELECT 'RoomType (reserved)', COUNT(*) FROM dw.FactBookings WHERE ReservedRoomTypeKey = 0
UNION ALL SELECT 'RoomType (assigned)', COUNT(*) FROM dw.FactBookings WHERE AssignedRoomTypeKey = 0
UNION ALL SELECT 'Country',             COUNT(*) FROM dw.FactBookings WHERE CountryKey = 0
UNION ALL SELECT 'MarketSegment',       COUNT(*) FROM dw.FactBookings WHERE MarketSegmentKey = 0
UNION ALL SELECT 'Channel',             COUNT(*) FROM dw.FactBookings WHERE ChannelKey = 0
UNION ALL SELECT 'CustomerType',        COUNT(*) FROM dw.FactBookings WHERE CustomerTypeKey = 0
UNION ALL SELECT 'MealPlan',            COUNT(*) FROM dw.FactBookings WHERE MealPlanKey = 0
UNION ALL SELECT 'DepositType',         COUNT(*) FROM dw.FactBookings WHERE DepositTypeKey = 0
UNION ALL SELECT 'ArrivalDate',         COUNT(*) FROM dw.FactBookings WHERE ArrivalDateKey = 0;
GO

/* ---------------------------------------------------------------------------
   V8  BUSINESS-RULE COMPLIANCE
   EXPECTED: all three counts are 0.
       Zero-guest bookings must not be in the fact table.
       Negative ADR must not be in the fact table.
       Zero-night bookings must not be in the fact table.
   -------------------------------------------------------------------------- */
SELECT
    SUM(CASE WHEN TotalGuests = 0 THEN 1 ELSE 0 END) AS ZeroGuestRows,
    SUM(CASE WHEN Adr < 0         THEN 1 ELSE 0 END) AS NegativeAdrRows,
    SUM(CASE WHEN TotalNights = 0 THEN 1 ELSE 0 END) AS ZeroNightRows
FROM dw.FactBookings;
GO

/* ---------------------------------------------------------------------------
   V9  MEASURE RECONCILIATION AGAINST THE SOURCE FILE
   EXPECTED (measured on the real file after dedupe and the three reject rules):
       Fact rows            86,637
       Total revenue        34,446,254.93
       Average ADR             107.1849
       Average total nights      3.6532
       Average lead time        80.2923
   This is the query to run live during the demo: it shows the ETL did not
   change the numbers, it only cleaned and reshaped them.
   -------------------------------------------------------------------------- */
SELECT
    COUNT(*)                        AS FactRows,
    CAST(SUM(Revenue) AS DECIMAL(18,2)) AS TotalRevenue,
    CAST(AVG(Adr)     AS DECIMAL(18,4)) AS AverageAdr,
    CAST(AVG(CAST(TotalNights AS DECIMAL(10,4))) AS DECIMAL(10,4)) AS AverageNights,
    CAST(AVG(CAST(LeadTimeDays AS DECIMAL(10,4))) AS DECIMAL(10,4)) AS AverageLeadTime
FROM dw.FactBookings;
GO

/* ---------------------------------------------------------------------------
   V10  DATE COVERAGE
   EXPECTED:
       Earliest arrival   2015-07-01
       Latest arrival     2017-08-31
       Earliest status    2014-10-17
       Latest status      2017-09-14
   Both dates must be inside DimDate, otherwise a Power BI time-intelligence
   measure returns blank for those rows.
   -------------------------------------------------------------------------- */
SELECT
    MIN(da.FullDate) AS EarliestArrival,
    MAX(da.FullDate) AS LatestArrival,
    MIN(ds.FullDate) AS EarliestStatus,
    MAX(ds.FullDate) AS LatestStatus,
    (SELECT MIN(FullDate) FROM dw.DimDate WHERE DateKey > 0) AS DimDateStart,
    (SELECT MAX(FullDate) FROM dw.DimDate WHERE DateKey > 0) AS DimDateEnd
FROM dw.FactBookings f
    INNER JOIN dw.DimDate da ON da.DateKey = f.ArrivalDateKey
    INNER JOIN dw.DimDate ds ON ds.DateKey = f.StatusDateKey;
GO

/* ---------------------------------------------------------------------------
   V11  DIMENSION MEMBER COUNTS
   EXPECTED (includes the Unknown member):
       DimHotel 3 | DimDate 1827 | DimRoomType 13 | DimMarketSegment 8
       DimDistributionChannel 5 | DimCountry 178 | DimCustomerType 5
       DimMealPlan 5 | DimDepositType 4
   -------------------------------------------------------------------------- */
SELECT 'DimHotel' AS Dimension, COUNT(*) AS Members FROM dw.DimHotel
UNION ALL SELECT 'DimDate',               COUNT(*) FROM dw.DimDate
UNION ALL SELECT 'DimRoomType',           COUNT(*) FROM dw.DimRoomType
UNION ALL SELECT 'DimMarketSegment',      COUNT(*) FROM dw.DimMarketSegment
UNION ALL SELECT 'DimDistributionChannel',COUNT(*) FROM dw.DimDistributionChannel
UNION ALL SELECT 'DimCountry',            COUNT(*) FROM dw.DimCountry
UNION ALL SELECT 'DimCustomerType',       COUNT(*) FROM dw.DimCustomerType
UNION ALL SELECT 'DimMealPlan',           COUNT(*) FROM dw.DimMealPlan
UNION ALL SELECT 'DimDepositType',        COUNT(*) FROM dw.DimDepositType;
GO

/* ---------------------------------------------------------------------------
   V12  AUDIT TRAIL
   The last runs, newest first. This is the table the report's reproducibility
   section screenshots.
   -------------------------------------------------------------------------- */
SELECT TOP (20)
    RunId, PackageName, StartTime, EndTime,
    DATEDIFF(SECOND, StartTime, ISNULL(EndTime, SYSDATETIME())) AS DurationSeconds,
    Status, RowsExtracted, RowsDuplicatesRemoved, RowsRejected, RowsLoadedFact
FROM audit.EtlAudit
ORDER BY RunId DESC;
GO

/* ---------------------------------------------------------------------------
   V13  THE BUSINESS QUESTIONS, ANSWERED FROM THE VIEW
   Not a validation query: this is the evidence the report's insights are
   backed by real numbers. Each row is one of the brief's questions.
   -------------------------------------------------------------------------- */

/* Cancellation rate by hotel and deposit type */
SELECT HotelName, DepositType,
       COUNT(*)                                        AS Bookings,
       SUM(CAST(IsCanceled AS INT))                    AS Cancellations,
       CAST(100.0 * SUM(CAST(IsCanceled AS INT)) / COUNT(*) AS DECIMAL(6,2)) AS CancelRatePct
FROM dw.vw_BookingAnalysis
GROUP BY HotelName, DepositType
ORDER BY HotelName, CancelRatePct DESC;
GO

/* Revenue and ADR by market segment */
SELECT MarketSegment,
       COUNT(*)                          AS Bookings,
       CAST(SUM(Revenue) AS DECIMAL(18,2)) AS Revenue,
       CAST(AVG(Adr) AS DECIMAL(10,2))   AS AvgAdr,
       CAST(AVG(CAST(TotalNights AS DECIMAL(10,2))) AS DECIMAL(10,2)) AS AvgNights
FROM dw.vw_BookingAnalysis
GROUP BY MarketSegment
ORDER BY Revenue DESC;
GO

/* Seasonality: revenue by arrival month */
SELECT ArrivalYear, ArrivalMonthNumber, ArrivalMonthName,
       COUNT(*)                            AS Bookings,
       CAST(SUM(Revenue) AS DECIMAL(18,2)) AS Revenue,
       CAST(AVG(Adr) AS DECIMAL(10,2))     AS AvgAdr
FROM dw.vw_BookingAnalysis
GROUP BY ArrivalYear, ArrivalMonthNumber, ArrivalMonthName
ORDER BY ArrivalYear, ArrivalMonthNumber;
GO

PRINT '04_views_and_validation.sql completed: view dw.vw_BookingAnalysis created and 13 validation queries defined.';
GO
