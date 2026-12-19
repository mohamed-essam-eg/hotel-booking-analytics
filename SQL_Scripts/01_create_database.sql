/* ============================================================================
   01_create_database.sql
   Project : Hotel Booking and Hospitality Analytics (Idea 6)
   Course  : Data Management - Final Team Project (SSIS + SQL Server + Power BI)
   Purpose : Create the database and the three schemas used by the solution.
   Run     : First script. Run once, in SQL Server Management Studio (SSMS).

   Schema roles
   ------------
   stg    Staging. Raw source data exactly as it arrives. No business rules,
          no keys, no constraints that could make a row fail to load.
   dw     Data warehouse. The star schema (dimensions + fact) plus the error
          table. This is the database Power BI connects to.
   audit  ETL observability. One row per package run and one row per rejected
          record, so the run can be explained after the fact.
   ========================================================================== */

IF DB_ID('HotelBookingDW') IS NULL
BEGIN
    CREATE DATABASE HotelBookingDW;
END;
GO

ALTER DATABASE HotelBookingDW SET RECOVERY SIMPLE;
GO

USE HotelBookingDW;
GO

/* ----------------------------------------------------------------------------
   Schemas. CREATE SCHEMA must be the only statement in its batch, so each
   schema gets its own GO block.
   -------------------------------------------------------------------------- */
IF SCHEMA_ID('stg') IS NULL
    EXEC('CREATE SCHEMA stg AUTHORIZATION dbo;');
GO

IF SCHEMA_ID('dw') IS NULL
    EXEC('CREATE SCHEMA dw AUTHORIZATION dbo;');
GO

IF SCHEMA_ID('audit') IS NULL
    EXEC('CREATE SCHEMA audit AUTHORIZATION dbo;');
GO

/* DATEFIRST 1 makes Monday = 1 ... Sunday = 7 for every session that runs the
   scripts below. The Date dimension relies on this, so it is set here and
   repeated at the top of any script that touches dates. */
SET DATEFIRST 1;
GO

PRINT '01_create_database.sql completed: database HotelBookingDW and schemas stg, dw, audit are ready.';
GO
