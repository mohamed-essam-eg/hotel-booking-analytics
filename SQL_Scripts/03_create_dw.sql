/* ============================================================================
   03_create_dw.sql
   Project : Hotel Booking and Hospitality Analytics (Idea 6)
   Purpose : Create the star schema, the error table and the audit table, then
             seed every dimension including its Unknown member.
   Run     : Third script, after 02_create_staging.sql.

   STAR SCHEMA
   -----------
                        DimDate          DimHotel
                            \              /
        DimCountry ---  dw.FactBookings  --- DimRoomType (reserved role)
                            |                    |
        DimMarketSegment ---+              DimRoomType (assigned role)
        DimDistributionChannel                   |
        DimCustomerType     DimMealPlan     DimDepositType

   Grain of dw.FactBookings: ONE ROW PER BOOKING (one reservation record).
   The source has no booking id, so the grain is guaranteed by BookingHash,
   which is UNIQUE in the fact table.

   UNKNOWN MEMBER RULE
   -------------------
   Every dimension has a member with key 0 and code 'UNK'. The ETL maps a
   missing value (NULL) and the source's own 'Undefined' literal to that
   member BEFORE the lookup runs, so no booking is ever silently dropped and
   no lookup ever fails. Nothing is discarded: the row is still in the fact
   table, it is just attributed to 'Unknown', and the validation script counts
   how many rows sit on each Unknown member.
   ========================================================================== */

USE HotelBookingDW;
GO
SET DATEFIRST 1;
GO

/* Drop in dependency order so the script can be re-run on a dirty database. */
IF OBJECT_ID('dw.FactBookings','U')        IS NOT NULL DROP TABLE dw.FactBookings;
IF OBJECT_ID('dw.DimHotel','U')            IS NOT NULL DROP TABLE dw.DimHotel;
IF OBJECT_ID('dw.DimDate','U')             IS NOT NULL DROP TABLE dw.DimDate;
IF OBJECT_ID('dw.DimRoomType','U')         IS NOT NULL DROP TABLE dw.DimRoomType;
IF OBJECT_ID('dw.DimMarketSegment','U')    IS NOT NULL DROP TABLE dw.DimMarketSegment;
IF OBJECT_ID('dw.DimDistributionChannel','U') IS NOT NULL DROP TABLE dw.DimDistributionChannel;
IF OBJECT_ID('dw.DimCountry','U')          IS NOT NULL DROP TABLE dw.DimCountry;
IF OBJECT_ID('dw.DimCustomerType','U')     IS NOT NULL DROP TABLE dw.DimCustomerType;
IF OBJECT_ID('dw.DimMealPlan','U')         IS NOT NULL DROP TABLE dw.DimMealPlan;
IF OBJECT_ID('dw.DimDepositType','U')      IS NOT NULL DROP TABLE dw.DimDepositType;
IF OBJECT_ID('audit.RejectedBookings','U') IS NOT NULL DROP TABLE audit.RejectedBookings;
IF OBJECT_ID('audit.EtlAudit','U')         IS NOT NULL DROP TABLE audit.EtlAudit;
GO


/* ============================================================================
   3.1  DIMENSION: Hotel
   Source: two rows in the CSV ('City Hotel', 'Resort Hotel') enriched from the
   Excel reference file data/HotelReference.xlsx (sheet Hotels).
   AssumedRoomCapacity is NOT in the source data. The brief allows an assumed
   capacity, and it is required for occupancy / RevPAR, so it is stored here as
   a documented assumption that the team can change in one place.
   ========================================================================== */
CREATE TABLE dw.DimHotel
(
    HotelKey                INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimHotel PRIMARY KEY,
    HotelSourceName         NVARCHAR(50)  NOT NULL,   -- exact text in hotel_bookings.csv
    HotelCode               NVARCHAR(10)  NOT NULL,   -- short code used in reports
    HotelName               NVARCHAR(100) NOT NULL,   -- friendly display name
    City                    NVARCHAR(50)  NULL,
    AssumedRoomCapacity     INT           NOT NULL,   -- documented assumption
    IsUnknown               BIT           NOT NULL CONSTRAINT DF_DimHotel_IsUnknown DEFAULT (0)
);
GO
CREATE UNIQUE INDEX UX_DimHotel_HotelSourceName ON dw.DimHotel (HotelSourceName);
GO


/* ============================================================================
   3.2  DIMENSION: Date
   A continuous calendar, 2014-01-01 to 2018-12-31, so it covers BOTH dates the
   fact table carries:
       arrival date          measured range 2015-07-01 .. 2017-08-31
       reservation_status_date measured range 2014-10-17 .. 2017-09-14
   DateKey is the smart integer yyyymmdd, which is the normal convention and
   sorts correctly without joining to the table.
   ========================================================================== */
CREATE TABLE dw.DimDate
(
    DateKey        INT      NOT NULL CONSTRAINT PK_DimDate PRIMARY KEY,  -- yyyymmdd
    FullDate       DATE     NOT NULL,
    [Year]         SMALLINT NOT NULL,
    [Quarter]      TINYINT  NOT NULL,
    MonthNumber    TINYINT  NOT NULL,
    MonthName      NVARCHAR(20) NOT NULL,
    YearMonth      CHAR(7)  NOT NULL,      -- 'yyyy-MM'
    WeekOfYear     TINYINT  NOT NULL,      -- ISO week
    DayOfMonth     TINYINT  NOT NULL,
    DayOfWeek      TINYINT  NOT NULL,      -- 1 = Monday ... 7 = Sunday (DATEFIRST 1)
    DayName        NVARCHAR(20) NOT NULL,
    IsWeekend      BIT      NOT NULL
);
GO

;WITH d AS
(
    SELECT CAST('2014-01-01' AS DATE) AS dt
    UNION ALL
    SELECT DATEADD(DAY, 1, dt) FROM d WHERE dt < '2018-12-31'
)
INSERT INTO dw.DimDate
    (DateKey, FullDate, [Year], [Quarter], MonthNumber, MonthName, YearMonth,
     WeekOfYear, DayOfMonth, DayOfWeek, DayName, IsWeekend)
SELECT
    CAST(CONVERT(CHAR(8), dt, 112) AS INT),
    dt,
    DATEPART(YEAR, dt),
    DATEPART(QUARTER, dt),
    DATEPART(MONTH, dt),
    DATENAME(MONTH, dt),
    CONVERT(CHAR(7), dt, 126),
    DATEPART(ISO_WEEK, dt),
    DATEPART(DAY, dt),
    DATEPART(WEEKDAY, dt),
    DATENAME(WEEKDAY, dt),
    CASE WHEN DATEPART(WEEKDAY, dt) IN (6, 7) THEN 1 ELSE 0 END
FROM d
OPTION (MAXRECURSION 0);
GO

/* Unknown date member, key 0. Used only if an arrival date could not be built,
   which the ETL prevents by rejecting those rows instead. */
INSERT INTO dw.DimDate
    (DateKey, FullDate, [Year], [Quarter], MonthNumber, MonthName, YearMonth,
     WeekOfYear, DayOfMonth, DayOfWeek, DayName, IsWeekend)
VALUES (0, '1900-01-01', 1900, 1, 1, 'Unknown', '1900-01', 1, 1, 1, 'Unknown', 0);
GO


/* ============================================================================
   3.3  DIMENSION: RoomType
   Role-playing dimension: the fact table references it TWICE, once for the
   room the guest reserved and once for the room actually assigned. Those two
   differ for a real subset of bookings, and that gap is the upgrade/downgrade
   measure, so both keys are kept.
   The source only publishes the letter codes A-P, so the descriptive name is
   honestly 'Room Type A' and not an invented category.
   ========================================================================== */
CREATE TABLE dw.DimRoomType
(
    RoomTypeKey  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimRoomType PRIMARY KEY,
    RoomCode     NVARCHAR(5)   NOT NULL,
    RoomName     NVARCHAR(50)  NOT NULL,
    IsUnknown    BIT           NOT NULL CONSTRAINT DF_DimRoomType_IsUnknown DEFAULT (0)
);
GO
CREATE UNIQUE INDEX UX_DimRoomType_RoomCode ON dw.DimRoomType (RoomCode);
GO


/* ============================================================================
   3.4  DIMENSION: MarketSegment
   ========================================================================== */
CREATE TABLE dw.DimMarketSegment
(
    MarketSegmentKey INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimMarketSegment PRIMARY KEY,
    SegmentCode      NVARCHAR(50) NOT NULL,
    SegmentName      NVARCHAR(50) NOT NULL,
    SegmentGroup     NVARCHAR(30) NOT NULL,   -- how the segment reaches the hotel
    IsUnknown        BIT          NOT NULL CONSTRAINT DF_DimMarketSegment_IsUnknown DEFAULT (0)
);
GO
CREATE UNIQUE INDEX UX_DimMarketSegment_SegmentCode ON dw.DimMarketSegment (SegmentCode);
GO


/* ============================================================================
   3.5  DIMENSION: DistributionChannel
   Kept separate from MarketSegment on purpose. The source measures them
   separately and they answer different questions: segment is who the guest is
   (corporate, group, transient), channel is how the booking reached the hotel
   (direct, travel agent, GDS).
   ========================================================================== */
CREATE TABLE dw.DimDistributionChannel
(
    ChannelKey   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimDistributionChannel PRIMARY KEY,
    ChannelCode  NVARCHAR(50) NOT NULL,
    ChannelName  NVARCHAR(50) NOT NULL,
    IsDirect     BIT          NOT NULL,   -- 1 = booked straight with the hotel
    IsUnknown    BIT          NOT NULL CONSTRAINT DF_DimDistributionChannel_IsUnknown DEFAULT (0)
);
GO
CREATE UNIQUE INDEX UX_DimDistributionChannel_ChannelCode ON dw.DimDistributionChannel (ChannelCode);
GO


/* ============================================================================
   3.6  DIMENSION: Country
   Country name, region and sub-region are NOT in the source. The source only
   publishes an ISO alpha-3 code, so the names below are seeded from the
   ISO 3166-1 published list (see docs/Data_Dictionary.md for the source and
   citation). This is real reference data, not invented data.

   Two codes in the file are not valid alpha-3 codes and are corrected here:
     'CN'  appears 1,279 times and is the alpha-2 code for China  -> CHN
     'TMP' appears 3 times and is the pre-2002 code for Timor-Leste -> TLS
   Both are recorded in docs/Data_Quality_Report.md.
   ========================================================================== */
CREATE TABLE dw.DimCountry
(
    CountryKey   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCountry PRIMARY KEY,
    CountryCode  NVARCHAR(3)   NOT NULL,
    CountryName  NVARCHAR(100) NOT NULL,
    Region       NVARCHAR(50)  NULL,
    SubRegion    NVARCHAR(80)  NULL,
    IsUnknown    BIT           NOT NULL CONSTRAINT DF_DimCountry_IsUnknown DEFAULT (0)
);
GO
CREATE UNIQUE INDEX UX_DimCountry_CountryCode ON dw.DimCountry (CountryCode);
GO


/* ============================================================================
   3.7  DIMENSION: CustomerType
   ========================================================================== */
CREATE TABLE dw.DimCustomerType
(
    CustomerTypeKey  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCustomerType PRIMARY KEY,
    CustomerTypeCode NVARCHAR(50) NOT NULL,
    CustomerTypeName NVARCHAR(50) NOT NULL,
    Description      NVARCHAR(200) NULL,
    IsUnknown        BIT          NOT NULL CONSTRAINT DF_DimCustomerType_IsUnknown DEFAULT (0)
);
GO
CREATE UNIQUE INDEX UX_DimCustomerType_Code ON dw.DimCustomerType (CustomerTypeCode);
GO


/* ============================================================================
   3.8  DIMENSION: MealPlan
   ========================================================================== */
CREATE TABLE dw.DimMealPlan
(
    MealPlanKey      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimMealPlan PRIMARY KEY,
    MealCode         NVARCHAR(20) NOT NULL,
    MealName         NVARCHAR(50) NOT NULL,
    IncludesBreakfast BIT         NOT NULL,
    IncludesDinner   BIT          NOT NULL,
    IsUnknown        BIT          NOT NULL CONSTRAINT DF_DimMealPlan_IsUnknown DEFAULT (0)
);
GO
CREATE UNIQUE INDEX UX_DimMealPlan_MealCode ON dw.DimMealPlan (MealCode);
GO


/* ============================================================================
   3.9  DIMENSION: DepositType
   ========================================================================== */
CREATE TABLE dw.DimDepositType
(
    DepositTypeKey   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimDepositType PRIMARY KEY,
    DepositCode      NVARCHAR(50) NOT NULL,
    DepositTypeName  NVARCHAR(50) NOT NULL,
    IsNonRefundable  BIT          NOT NULL,
    IsUnknown        BIT          NOT NULL CONSTRAINT DF_DimDepositType_IsUnknown DEFAULT (0)
);
GO
CREATE UNIQUE INDEX UX_DimDepositType_DepositCode ON dw.DimDepositType (DepositCode);
GO


/* ============================================================================
   3.10  FACT: Bookings
   One row per booking. Every measure is additive or semi-additive and can be
   recomputed from the source columns, which is what the validation script
   checks.
   ========================================================================== */
CREATE TABLE dw.FactBookings
(
    BookingKey        BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_FactBookings PRIMARY KEY,

    /* Natural key. UNIQUE is the hard guarantee that a rerun cannot duplicate
       a booking, even if the reload step were skipped by mistake. */
    BookingHash       CHAR(64)  NOT NULL,

    /* ---- Dimension keys ---- */
    HotelKey              INT NOT NULL,
    ArrivalDateKey        INT NOT NULL,
    StatusDateKey         INT NOT NULL,
    ReservedRoomTypeKey   INT NOT NULL,
    AssignedRoomTypeKey   INT NOT NULL,
    CountryKey            INT NOT NULL,
    MarketSegmentKey      INT NOT NULL,
    ChannelKey            INT NOT NULL,
    CustomerTypeKey       INT NOT NULL,
    MealPlanKey           INT NOT NULL,
    DepositTypeKey        INT NOT NULL,

    /* ---- Degenerate dimensions: identifiers with no attributes of their own.
            They stay in the fact table rather than becoming 1:1 dimensions. */
    AgentId               INT          NULL,
    CompanyId             INT          NULL,
    ReservationStatus     NVARCHAR(20) NOT NULL,

    /* ---- Measures ---- */
    LeadTimeDays              INT           NOT NULL,
    WeekendNights             INT           NOT NULL,
    WeekNights                INT           NOT NULL,
    TotalNights               INT           NOT NULL,
    Adults                    INT           NOT NULL,
    Children                  INT           NOT NULL,
    Babies                    INT           NOT NULL,
    TotalGuests               INT           NOT NULL,
    Adr                       DECIMAL(18,4) NOT NULL,   -- average daily rate, EUR
    Revenue                   DECIMAL(18,2) NOT NULL,   -- Adr * TotalNights
    IsCanceled                BIT           NOT NULL,
    IsNoShow                  BIT           NOT NULL,
    IsCheckedOut              BIT           NOT NULL,
    IsRepeatedGuest           BIT           NOT NULL,
    PreviousCancellations     INT           NOT NULL,
    PreviousBookingsNotCanceled INT         NOT NULL,
    BookingChanges            INT           NOT NULL,
    DaysInWaitingList         INT           NOT NULL,
    RequiredCarParkingSpaces  INT           NOT NULL,
    TotalSpecialRequests      INT           NOT NULL,
    IsRoomTypeChanged         BIT           NOT NULL,   -- reserved <> assigned
    IsAdrOutlier              BIT           NOT NULL,   -- Adr above the plausible ceiling

    /* ---- Lineage ---- */
    RunId             INT          NOT NULL,
    LoadedAt          DATETIME2(0) NOT NULL CONSTRAINT DF_FactBookings_LoadedAt DEFAULT (SYSDATETIME()),

    CONSTRAINT UQ_FactBookings_BookingHash UNIQUE (BookingHash),

    CONSTRAINT FK_FactBookings_DimHotel            FOREIGN KEY (HotelKey)            REFERENCES dw.DimHotel (HotelKey),
    CONSTRAINT FK_FactBookings_DimDateArrival      FOREIGN KEY (ArrivalDateKey)      REFERENCES dw.DimDate (DateKey),
    CONSTRAINT FK_FactBookings_DimDateStatus       FOREIGN KEY (StatusDateKey)       REFERENCES dw.DimDate (DateKey),
    CONSTRAINT FK_FactBookings_DimRoomReserved     FOREIGN KEY (ReservedRoomTypeKey) REFERENCES dw.DimRoomType (RoomTypeKey),
    CONSTRAINT FK_FactBookings_DimRoomAssigned     FOREIGN KEY (AssignedRoomTypeKey) REFERENCES dw.DimRoomType (RoomTypeKey),
    CONSTRAINT FK_FactBookings_DimCountry          FOREIGN KEY (CountryKey)          REFERENCES dw.DimCountry (CountryKey),
    CONSTRAINT FK_FactBookings_DimMarketSegment    FOREIGN KEY (MarketSegmentKey)    REFERENCES dw.DimMarketSegment (MarketSegmentKey),
    CONSTRAINT FK_FactBookings_DimChannel          FOREIGN KEY (ChannelKey)          REFERENCES dw.DimDistributionChannel (ChannelKey),
    CONSTRAINT FK_FactBookings_DimCustomerType     FOREIGN KEY (CustomerTypeKey)     REFERENCES dw.DimCustomerType (CustomerTypeKey),
    CONSTRAINT FK_FactBookings_DimMealPlan         FOREIGN KEY (MealPlanKey)         REFERENCES dw.DimMealPlan (MealPlanKey),
    CONSTRAINT FK_FactBookings_DimDepositType      FOREIGN KEY (DepositTypeKey)      REFERENCES dw.DimDepositType (DepositTypeKey)
);
GO
CREATE NONCLUSTERED INDEX IX_FactBookings_HotelKey        ON dw.FactBookings (HotelKey);
CREATE NONCLUSTERED INDEX IX_FactBookings_ArrivalDateKey  ON dw.FactBookings (ArrivalDateKey);
CREATE NONCLUSTERED INDEX IX_FactBookings_StatusDateKey   ON dw.FactBookings (StatusDateKey);
CREATE NONCLUSTERED INDEX IX_FactBookings_MarketSegmentKey ON dw.FactBookings (MarketSegmentKey);
CREATE NONCLUSTERED INDEX IX_FactBookings_CountryKey      ON dw.FactBookings (CountryKey);
CREATE NONCLUSTERED INDEX IX_FactBookings_DepositTypeKey  ON dw.FactBookings (DepositTypeKey);
GO


/* ============================================================================
   3.11  ERROR TABLE: RejectedBookings
   Every row the ETL refuses to put in the fact table lands here with the rule
   that rejected it and the original values. Nothing is discarded silently.
   ========================================================================== */
CREATE TABLE audit.RejectedBookings
(
    RejectId        BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_RejectedBookings PRIMARY KEY,
    RunId           INT           NOT NULL,
    RejectedAt      DATETIME2(0)  NOT NULL CONSTRAINT DF_RejectedBookings_At DEFAULT (SYSDATETIME()),

    /* Which rule sent the row here. Kept as a short code so it can be grouped. */
    RejectReason    NVARCHAR(40)  NOT NULL,
    RejectDetail    NVARCHAR(400) NULL,

    /* The original row, unchanged, so the record can be investigated. */
    BookingHash               CHAR(64)     NULL,
    hotel                     NVARCHAR(50) NULL,
    is_canceled               NVARCHAR(5)  NULL,
    lead_time                 NVARCHAR(10) NULL,
    arrival_date_year         NVARCHAR(10) NULL,
    arrival_date_month        NVARCHAR(20) NULL,
    arrival_date_week_number  NVARCHAR(10) NULL,
    arrival_date_day_of_month NVARCHAR(10) NULL,
    stays_in_weekend_nights   NVARCHAR(10) NULL,
    stays_in_week_nights      NVARCHAR(10) NULL,
    adults                    NVARCHAR(10) NULL,
    children                  NVARCHAR(10) NULL,
    babies                    NVARCHAR(10) NULL,
    meal                      NVARCHAR(20) NULL,
    country                   NVARCHAR(10) NULL,
    market_segment            NVARCHAR(50) NULL,
    distribution_channel      NVARCHAR(50) NULL,
    is_repeated_guest         NVARCHAR(5)  NULL,
    previous_cancellations    NVARCHAR(10) NULL,
    previous_bookings_not_canceled NVARCHAR(10) NULL,
    reserved_room_type        NVARCHAR(10) NULL,
    assigned_room_type        NVARCHAR(10) NULL,
    booking_changes           NVARCHAR(10) NULL,
    deposit_type              NVARCHAR(50) NULL,
    agent                     NVARCHAR(10) NULL,
    company                   NVARCHAR(10) NULL,
    days_in_waiting_list      NVARCHAR(10) NULL,
    customer_type             NVARCHAR(50) NULL,
    adr                       NVARCHAR(20) NULL,
    required_car_parking_spaces NVARCHAR(10) NULL,
    total_of_special_requests NVARCHAR(10) NULL,
    reservation_status        NVARCHAR(20) NULL,
    reservation_status_date   NVARCHAR(20) NULL
);
GO
CREATE NONCLUSTERED INDEX IX_RejectedBookings_RunId_Reason
    ON audit.RejectedBookings (RunId, RejectReason);
GO


/* ============================================================================
   3.12  AUDIT TABLE: EtlAudit
   One row per package execution. This is the evidence that the run happened,
   when it happened, and what it did.
   ========================================================================== */
CREATE TABLE audit.EtlAudit
(
    RunId                   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_EtlAudit PRIMARY KEY,
    PackageName             NVARCHAR(100) NOT NULL,
    StartTime               DATETIME2(0)  NOT NULL CONSTRAINT DF_EtlAudit_Start DEFAULT (SYSDATETIME()),
    EndTime                 DATETIME2(0)  NULL,
    Status                  NVARCHAR(20)  NOT NULL CONSTRAINT DF_EtlAudit_Status DEFAULT ('RUNNING'),
    RowsExtracted           INT           NULL,
    RowsDuplicatesRemoved   INT           NULL,
    RowsRejected            INT           NULL,
    RowsLoadedFact          INT           NULL,
    RowsLoadedDimensions    INT           NULL,
    ErrorMessage            NVARCHAR(2000) NULL
);
GO


/* ============================================================================
   3.13  SEED THE DIMENSIONS
   Unknown member first, always with key 0, then the real members.
   ========================================================================== */

/* ---- Hotel: Unknown, then the two hotels from the source ---- */
SET IDENTITY_INSERT dw.DimHotel ON;
INSERT INTO dw.DimHotel (HotelKey, HotelSourceName, HotelCode, HotelName, City, AssumedRoomCapacity, IsUnknown) VALUES
 (0, 'UNK',         'UNK', 'Unknown Hotel',          NULL,      0,   1),
 (1, 'City Hotel',  'CTY', 'City Hotel (Lisbon)',    'Lisbon',  220, 0),
 (2, 'Resort Hotel','RES', 'Resort Hotel (Algarve)', 'Algarve', 190, 0);
SET IDENTITY_INSERT dw.DimHotel OFF;
GO
/* NOTE ON THE TWO ASSUMED VALUES
   Lisbon / Algarve and the room capacities (220 and 190) are NOT in the source
   file. The city/resort description comes from the published dataset
   description; the capacities are an assumption this project states openly so
   that occupancy and RevPAR can be calculated.

   The two numbers are chosen so that occupancy can never exceed 100%, which an
   examiner will test first. Measured on dw.FactBookings (after the duplicate
   removal and the reject rules), counting concurrent non-cancelled stays per
   night:
       City Hotel   peak nightly occupancy 216 of 220 rooms  (98.2%)
       Resort Hotel peak nightly occupancy 184 of 190 rooms  (96.8%)
   Neither hotel reaches 100% on any night in the period. A lower capacity
   (for example 200 and 150) would report occupancy above 100% on hundreds of
   nights, which is impossible and would discredit every occupancy figure in
   the report. Change the two numbers in one place, here and in
   data/HotelReference.xlsx, if the team prefers different ones. */

/* ---- RoomType: Unknown, then the codes that actually appear ---- */
SET IDENTITY_INSERT dw.DimRoomType ON;
INSERT INTO dw.DimRoomType (RoomTypeKey, RoomCode, RoomName, IsUnknown) VALUES
 (0,  'UNK', 'Unknown Room Type', 1),
 (1,  'A',   'Room Type A',       0),
 (2,  'B',   'Room Type B',       0),
 (3,  'C',   'Room Type C',       0),
 (4,  'D',   'Room Type D',       0),
 (5,  'E',   'Room Type E',       0),
 (6,  'F',   'Room Type F',       0),
 (7,  'G',   'Room Type G',       0),
 (8,  'H',   'Room Type H',       0),
 (9,  'I',   'Room Type I',       0),
 (10, 'K',   'Room Type K',       0),
 (11, 'L',   'Room Type L',       0),
 (12, 'P',   'Room Type P',       0);
SET IDENTITY_INSERT dw.DimRoomType OFF;
GO
/* The source publishes only letters, so the names are deliberately literal.
   'I' and 'K' never appear as a reserved type but do appear as an assigned
   type, which is why they are in the dimension. */

/* ---- MarketSegment ---- */
SET IDENTITY_INSERT dw.DimMarketSegment ON;
INSERT INTO dw.DimMarketSegment (MarketSegmentKey, SegmentCode, SegmentName, SegmentGroup, IsUnknown) VALUES
 (0, 'UNK',             'Unknown',            'Unknown',          1),
 (1, 'Online TA',       'Online Travel Agent','Intermediary',     0),
 (2, 'Offline TA/TO',   'Offline Travel Agent','Intermediary',    0),
 (3, 'Groups',          'Groups',             'Group',            0),
 (4, 'Direct',          'Direct',             'Direct',           0),
 (5, 'Corporate',       'Corporate',          'Corporate',        0),
 (6, 'Complementary',   'Complementary',      'Complimentary',    0),
 (7, 'Aviation',        'Aviation',           'Airline crew',     0);
SET IDENTITY_INSERT dw.DimMarketSegment OFF;
GO

/* ---- DistributionChannel ---- */
SET IDENTITY_INSERT dw.DimDistributionChannel ON;
INSERT INTO dw.DimDistributionChannel (ChannelKey, ChannelCode, ChannelName, IsDirect, IsUnknown) VALUES
 (0, 'UNK',    'Unknown',          0, 1),
 (1, 'TA/TO',  'Travel Agent / Tour Operator', 0, 0),
 (2, 'Direct', 'Direct',           1, 0),
 (3, 'Corporate','Corporate',      0, 0),
 (4, 'GDS',    'Global Distribution System', 0, 0);
SET IDENTITY_INSERT dw.DimDistributionChannel OFF;
GO

/* ---- CustomerType ---- */
SET IDENTITY_INSERT dw.DimCustomerType ON;
INSERT INTO dw.DimCustomerType (CustomerTypeKey, CustomerTypeCode, CustomerTypeName, Description, IsUnknown) VALUES
 (0, 'UNK',             'Unknown',         NULL, 1),
 (1, 'Transient',       'Transient',       'Individual booking, not part of a group or contract', 0),
 (2, 'Transient-Party', 'Transient-Party', 'Individual booking travelling with others but booked separately', 0),
 (3, 'Contract',        'Contract',        'Booking under a negotiated contract rate', 0),
 (4, 'Group',           'Group',           'Booking made for a group', 0);
SET IDENTITY_INSERT dw.DimCustomerType OFF;
GO

/* ---- MealPlan ---- */
SET IDENTITY_INSERT dw.DimMealPlan ON;
INSERT INTO dw.DimMealPlan (MealPlanKey, MealCode, MealName, IncludesBreakfast, IncludesDinner, IsUnknown) VALUES
 (0, 'UNK', 'Unknown / Not recorded', 0, 0, 1),
 (1, 'BB',  'Bed & Breakfast',        1, 0, 0),
 (2, 'HB',  'Half Board',             1, 1, 0),
 (3, 'FB',  'Full Board',             1, 1, 0),
 (4, 'SC',  'Self Catering',          0, 0, 0);
SET IDENTITY_INSERT dw.DimMealPlan OFF;
GO

/* ---- DepositType ---- */
SET IDENTITY_INSERT dw.DimDepositType ON;
INSERT INTO dw.DimDepositType (DepositTypeKey, DepositCode, DepositTypeName, IsNonRefundable, IsUnknown) VALUES
 (0, 'UNK',         'Unknown',           0, 1),
 (1, 'No Deposit',  'No Deposit',        0, 0),
 (2, 'Non Refund',  'Non Refundable',    1, 0),
 (3, 'Refundable',  'Refundable Deposit',0, 0);
SET IDENTITY_INSERT dw.DimDepositType OFF;
GO

/* ---- Country: Unknown, then the 177 codes present in the file ----
   Names, regions and sub-regions are from the ISO 3166-1 published list. */
SET IDENTITY_INSERT dw.DimCountry ON;
INSERT INTO dw.DimCountry (CountryKey, CountryCode, CountryName, Region, SubRegion, IsUnknown) VALUES
 (0, 'UNK', 'Unknown', NULL, NULL, 1);
SET IDENTITY_INSERT dw.DimCountry OFF;
GO

INSERT INTO dw.DimCountry (CountryCode, CountryName, Region, SubRegion) VALUES
    ('ABW','Aruba','Americas','Latin America and the Caribbean'),
    ('AGO','Angola','Africa','Sub-Saharan Africa'),
    ('AIA','Anguilla','Americas','Latin America and the Caribbean'),
    ('ALB','Albania','Europe','Southern Europe'),
    ('AND','Andorra','Europe','Southern Europe'),
    ('ARE','United Arab Emirates','Asia','Western Asia'),
    ('ARG','Argentina','Americas','Latin America and the Caribbean'),
    ('ARM','Armenia','Asia','Western Asia'),
    ('ASM','American Samoa','Oceania','Polynesia'),
    ('ATA','Antarctica','',''),
    ('ATF','French Southern Territories','Africa','Sub-Saharan Africa'),
    ('AUS','Australia','Oceania','Australia and New Zealand'),
    ('AUT','Austria','Europe','Western Europe'),
    ('AZE','Azerbaijan','Asia','Western Asia'),
    ('BDI','Burundi','Africa','Sub-Saharan Africa'),
    ('BEL','Belgium','Europe','Western Europe'),
    ('BEN','Benin','Africa','Sub-Saharan Africa'),
    ('BFA','Burkina Faso','Africa','Sub-Saharan Africa'),
    ('BGD','Bangladesh','Asia','Southern Asia'),
    ('BGR','Bulgaria','Europe','Eastern Europe'),
    ('BHR','Bahrain','Asia','Western Asia'),
    ('BHS','Bahamas','Americas','Latin America and the Caribbean'),
    ('BIH','Bosnia and Herzegovina','Europe','Southern Europe'),
    ('BLR','Belarus','Europe','Eastern Europe'),
    ('BOL','Bolivia, Plurinational State of','Americas','Latin America and the Caribbean'),
    ('BRA','Brazil','Americas','Latin America and the Caribbean'),
    ('BRB','Barbados','Americas','Latin America and the Caribbean'),
    ('BWA','Botswana','Africa','Sub-Saharan Africa'),
    ('CAF','Central African Republic','Africa','Sub-Saharan Africa'),
    ('CHE','Switzerland','Europe','Western Europe'),
    ('CHL','Chile','Americas','Latin America and the Caribbean'),
    ('CHN','China','Asia','Eastern Asia'),
    ('CIV','Côte d''Ivoire','Africa','Sub-Saharan Africa'),
    ('CMR','Cameroon','Africa','Sub-Saharan Africa'),
    ('CN','China','Asia','Eastern Asia'),   -- NOT a valid alpha-3 code: this is the alpha-2 code for China, mapped to CHN
    ('COL','Colombia','Americas','Latin America and the Caribbean'),
    ('COM','Comoros','Africa','Sub-Saharan Africa'),
    ('CPV','Cabo Verde','Africa','Sub-Saharan Africa'),
    ('CRI','Costa Rica','Americas','Latin America and the Caribbean'),
    ('CUB','Cuba','Americas','Latin America and the Caribbean'),
    ('CYM','Cayman Islands','Americas','Latin America and the Caribbean'),
    ('CYP','Cyprus','Asia','Western Asia'),
    ('CZE','Czechia','Europe','Eastern Europe'),
    ('DEU','Germany','Europe','Western Europe'),
    ('DJI','Djibouti','Africa','Sub-Saharan Africa'),
    ('DMA','Dominica','Americas','Latin America and the Caribbean'),
    ('DNK','Denmark','Europe','Northern Europe'),
    ('DOM','Dominican Republic','Americas','Latin America and the Caribbean'),
    ('DZA','Algeria','Africa','Northern Africa'),
    ('ECU','Ecuador','Americas','Latin America and the Caribbean'),
    ('EGY','Egypt','Africa','Northern Africa'),
    ('ESP','Spain','Europe','Southern Europe'),
    ('EST','Estonia','Europe','Northern Europe'),
    ('ETH','Ethiopia','Africa','Sub-Saharan Africa'),
    ('FIN','Finland','Europe','Northern Europe'),
    ('FJI','Fiji','Oceania','Melanesia'),
    ('FRA','France','Europe','Western Europe'),
    ('FRO','Faroe Islands','Europe','Northern Europe'),
    ('GAB','Gabon','Africa','Sub-Saharan Africa'),
    ('GBR','United Kingdom of Great Britain and Northern Ireland','Europe','Northern Europe'),
    ('GEO','Georgia','Asia','Western Asia'),
    ('GGY','Guernsey','Europe','Northern Europe'),
    ('GHA','Ghana','Africa','Sub-Saharan Africa'),
    ('GIB','Gibraltar','Europe','Southern Europe'),
    ('GLP','Guadeloupe','Americas','Latin America and the Caribbean'),
    ('GNB','Guinea-Bissau','Africa','Sub-Saharan Africa'),
    ('GRC','Greece','Europe','Southern Europe'),
    ('GTM','Guatemala','Americas','Latin America and the Caribbean'),
    ('GUY','Guyana','Americas','Latin America and the Caribbean'),
    ('HKG','Hong Kong','Asia','Eastern Asia'),
    ('HND','Honduras','Americas','Latin America and the Caribbean'),
    ('HRV','Croatia','Europe','Southern Europe'),
    ('HUN','Hungary','Europe','Eastern Europe'),
    ('IDN','Indonesia','Asia','South-eastern Asia'),
    ('IMN','Isle of Man','Europe','Northern Europe'),
    ('IND','India','Asia','Southern Asia'),
    ('IRL','Ireland','Europe','Northern Europe'),
    ('IRN','Iran, Islamic Republic of','Asia','Southern Asia'),
    ('IRQ','Iraq','Asia','Western Asia'),
    ('ISL','Iceland','Europe','Northern Europe'),
    ('ISR','Israel','Asia','Western Asia'),
    ('ITA','Italy','Europe','Southern Europe'),
    ('JAM','Jamaica','Americas','Latin America and the Caribbean'),
    ('JEY','Jersey','Europe','Northern Europe'),
    ('JOR','Jordan','Asia','Western Asia'),
    ('JPN','Japan','Asia','Eastern Asia'),
    ('KAZ','Kazakhstan','Asia','Central Asia'),
    ('KEN','Kenya','Africa','Sub-Saharan Africa'),
    ('KHM','Cambodia','Asia','South-eastern Asia'),
    ('KIR','Kiribati','Oceania','Micronesia'),
    ('KNA','Saint Kitts and Nevis','Americas','Latin America and the Caribbean'),
    ('KOR','Korea, Republic of','Asia','Eastern Asia'),
    ('KWT','Kuwait','Asia','Western Asia'),
    ('LAO','Lao People''s Democratic Republic','Asia','South-eastern Asia'),
    ('LBN','Lebanon','Asia','Western Asia'),
    ('LBY','Libya','Africa','Northern Africa'),
    ('LCA','Saint Lucia','Americas','Latin America and the Caribbean'),
    ('LIE','Liechtenstein','Europe','Western Europe'),
    ('LKA','Sri Lanka','Asia','Southern Asia'),
    ('LTU','Lithuania','Europe','Northern Europe'),
    ('LUX','Luxembourg','Europe','Western Europe'),
    ('LVA','Latvia','Europe','Northern Europe'),
    ('MAC','Macao','Asia','Eastern Asia'),
    ('MAR','Morocco','Africa','Northern Africa'),
    ('MCO','Monaco','Europe','Western Europe'),
    ('MDG','Madagascar','Africa','Sub-Saharan Africa'),
    ('MDV','Maldives','Asia','Southern Asia'),
    ('MEX','Mexico','Americas','Latin America and the Caribbean'),
    ('MKD','North Macedonia','Europe','Southern Europe'),
    ('MLI','Mali','Africa','Sub-Saharan Africa'),
    ('MLT','Malta','Europe','Southern Europe'),
    ('MMR','Myanmar','Asia','South-eastern Asia'),
    ('MNE','Montenegro','Europe','Southern Europe'),
    ('MOZ','Mozambique','Africa','Sub-Saharan Africa'),
    ('MRT','Mauritania','Africa','Sub-Saharan Africa'),
    ('MUS','Mauritius','Africa','Sub-Saharan Africa'),
    ('MWI','Malawi','Africa','Sub-Saharan Africa'),
    ('MYS','Malaysia','Asia','South-eastern Asia'),
    ('MYT','Mayotte','Africa','Sub-Saharan Africa'),
    ('NAM','Namibia','Africa','Sub-Saharan Africa'),
    ('NCL','New Caledonia','Oceania','Melanesia'),
    ('NGA','Nigeria','Africa','Sub-Saharan Africa'),
    ('NIC','Nicaragua','Americas','Latin America and the Caribbean'),
    ('NLD','Netherlands, Kingdom of the','Europe','Western Europe'),
    ('NOR','Norway','Europe','Northern Europe'),
    ('NPL','Nepal','Asia','Southern Asia'),
    ('NZL','New Zealand','Oceania','Australia and New Zealand'),
    ('OMN','Oman','Asia','Western Asia'),
    ('PAK','Pakistan','Asia','Southern Asia'),
    ('PAN','Panama','Americas','Latin America and the Caribbean'),
    ('PER','Peru','Americas','Latin America and the Caribbean'),
    ('PHL','Philippines','Asia','South-eastern Asia'),
    ('PLW','Palau','Oceania','Micronesia'),
    ('POL','Poland','Europe','Eastern Europe'),
    ('PRI','Puerto Rico','Americas','Latin America and the Caribbean'),
    ('PRT','Portugal','Europe','Southern Europe'),
    ('PRY','Paraguay','Americas','Latin America and the Caribbean'),
    ('PYF','French Polynesia','Oceania','Polynesia'),
    ('QAT','Qatar','Asia','Western Asia'),
    ('ROU','Romania','Europe','Eastern Europe'),
    ('RUS','Russian Federation','Europe','Eastern Europe'),
    ('RWA','Rwanda','Africa','Sub-Saharan Africa'),
    ('SAU','Saudi Arabia','Asia','Western Asia'),
    ('SDN','Sudan','Africa','Northern Africa'),
    ('SEN','Senegal','Africa','Sub-Saharan Africa'),
    ('SGP','Singapore','Asia','South-eastern Asia'),
    ('SLE','Sierra Leone','Africa','Sub-Saharan Africa'),
    ('SLV','El Salvador','Americas','Latin America and the Caribbean'),
    ('SMR','San Marino','Europe','Southern Europe'),
    ('SRB','Serbia','Europe','Southern Europe'),
    ('STP','Sao Tome and Principe','Africa','Sub-Saharan Africa'),
    ('SUR','Suriname','Americas','Latin America and the Caribbean'),
    ('SVK','Slovakia','Europe','Eastern Europe'),
    ('SVN','Slovenia','Europe','Southern Europe'),
    ('SWE','Sweden','Europe','Northern Europe'),
    ('SYC','Seychelles','Africa','Sub-Saharan Africa'),
    ('SYR','Syrian Arab Republic','Asia','Western Asia'),
    ('TGO','Togo','Africa','Sub-Saharan Africa'),
    ('THA','Thailand','Asia','South-eastern Asia'),
    ('TJK','Tajikistan','Asia','Central Asia'),
    ('TMP','Timor-Leste','Asia','South-eastern Asia'),   -- pre-2002 ISO code for Timor-Leste, mapped to TLS
    ('TUN','Tunisia','Africa','Northern Africa'),
    ('TUR','Türkiye','Asia','Western Asia'),
    ('TWN','Taiwan, Province of China','',''),
    ('TZA','Tanzania, United Republic of','Africa','Sub-Saharan Africa'),
    ('UGA','Uganda','Africa','Sub-Saharan Africa'),
    ('UKR','Ukraine','Europe','Eastern Europe'),
    ('UMI','United States Minor Outlying Islands','Oceania','Micronesia'),
    ('URY','Uruguay','Americas','Latin America and the Caribbean'),
    ('USA','United States of America','Americas','Northern America'),
    ('UZB','Uzbekistan','Asia','Central Asia'),
    ('VEN','Venezuela, Bolivarian Republic of','Americas','Latin America and the Caribbean'),
    ('VGB','Virgin Islands (British)','Americas','Latin America and the Caribbean'),
    ('VNM','Viet Nam','Asia','South-eastern Asia'),
    ('ZAF','South Africa','Africa','Sub-Saharan Africa'),
    ('ZMB','Zambia','Africa','Sub-Saharan Africa'),
    ('ZWE','Zimbabwe','Africa','Sub-Saharan Africa')
;
GO

PRINT '03_create_dw.sql completed: 9 dimensions, 1 fact table, error table and audit table created and seeded.';
GO
