# Hotel Booking & Hospitality Analytics

![SQL Server](https://img.shields.io/badge/SQL%20Server-CC2927?style=flat-square&logo=microsoftsqlserver&logoColor=white)
![SSIS](https://img.shields.io/badge/SSIS-ETL-0078D4?style=flat-square&logo=microsoft&logoColor=white)
![Power BI](https://img.shields.io/badge/Power%20BI-F2C811?style=flat-square&logo=powerbi&logoColor=black)
![DAX](https://img.shields.io/badge/DAX-32%20measures-1f6feb?style=flat-square)

**Course:** Data Management (302)
**Project:** Final Team Project — End-to-End ETL with SSIS and Business Intelligence with Power BI

Faculty of Computers and Information Technology · Helwan National University
Academic Year 2026/2027 · Winter Semester · Level 3

> Team ID **6** · Team Leader ID **931240084** · Dataset **Hotel Booking Demand**
> **Selected Idea No. 6 — Hotel Booking and Hospitality Analytics**

---

## Table of contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Dataset](#dataset)
- [Repository structure](#repository-structure)
- [Key results](#key-results)
- [How to run](#how-to-run)
- [Report pages](#report-pages)
- [Team](#team)

---

## Overview

An end-to-end analytics solution for two Portuguese hotels — one city hotel and one resort hotel — built as a complete data pipeline:

**Three source types → SSIS ETL → SQL Server star schema → Power BI**

The project extracts booking data from Excel, flat files and SQL Server, cleans and validates it through an SSIS package, loads it into a star-schema reporting database with full audit logging, and presents the results in a four-page interactive Power BI report with 32 DAX measures.

---

## Architecture

```
┌──────────────┐   ┌──────────────┐   ┌──────────────┐
│    Excel     │   │  Flat Files  │   │  OLE DB      │
│  reference   │   │  city/resort │   │  source      │
└──────┬───────┘   └──────┬───────┘   └──────┬───────┘
       └──────────────────┼──────────────────┘
                          ▼
              ┌───────────────────────┐
              │   SSIS Data Flow      │
              │  conversion · derived │
              │  lookup · split · union│
              └───────────┬───────────┘
                          ▼
        ┌─────────────────────────────────┐
        │  SQL Server                     │
        │  staging → star schema + audit  │
        └────────────────┬────────────────┘
                         ▼
              ┌─────────────────────┐
              │  Power BI           │
              │  Power Query · DAX  │
              └─────────────────────┘
```

---

## Dataset

| Item | Value |
|---|---|
| Source | Hotel Booking Demand — Kaggle |
| URL | https://www.kaggle.com/datasets/jessemostipak/hotel-booking-demand |
| Citation | Antonio, N., de Almeida, A., & Nunes, L. (2019). *Hotel booking demand datasets*. Data in Brief, 22, 41–49. https://doi.org/10.1016/j.dib.2018.11.115 |
| Size | 119,390 rows × 32 columns |
| Period | 1 July 2015 – 31 August 2017 |
| Licence | CC BY 4.0 |

Source extracts in `Source_Files/`:

| File | Rows | Type |
|---|---|---|
| `city_hotel_bookings.csv` | 79,330 | Flat file |
| `resort_hotel_bookings.csv` | 40,060 | Flat file |
| `hotel_reference_data.xlsx` | — | Excel reference |

> The full `hotel_bookings.csv` is not committed because of its size. Download it from the URL above and place it in `Raw_Data/`.

---

## Repository structure

```
SQL_Scripts/          Database, staging, star schema, keys, validation queries
SSIS_Project/         SSIS solution (.sln) with the ETL package
Power_BI/             Power BI report (.pbix), four pages
Source_Files/         Source extracts read by the package
Raw_Data/             Original download (not committed)
```

---

## Key results

Three bases appear in this project, so every figure below is labelled with the base it is computed on:

- **All source bookings (119,390)** - the two source extracts exactly as delivered, before any cleaning.
- **Cleaned bookings (86,637)** - after removing 31,994 exact duplicate rows and the rows that fail the three reject rules (no guests, negative ADR, zero nights). This is the base of `dw.FactBookings`.
- **Valid bookings (119,389)** - the source rows after rejecting the one booking with a negative ADR. This is the base the Power BI report uses.

| KPI | Valid bookings (119,389) | Cleaned bookings (86,637) |
|---|---|---|
| Total bookings | 119,389 | 86,637 |
| Cancellation rate | 37.04% | 27.68% |
| Average daily rate (ADR) | 101.83 | 107.18 |
| Estimated revenue | 42.72M | 34.45M |
| Average stay length | 3.43 nights | 3.65 nights |
| Average lead time | 104.01 days | 80.3 days |

**Headline insight:** on the cleaned bookings the cancellation rate is 27.68%, a little over a quarter, and the city hotel cancels at a markedly higher rate than the resort (30.2% against 23.7%). Deposit policy is therefore the single highest-leverage decision in this business.

---

## How to run

1. **Database** — run the scripts in `SQL_Scripts/` in order in SQL Server Management Studio. They create the database, the staging tables, the reporting star schema, the keys and the ETL audit table.
2. **ETL** — open `SSIS_Project/Hotel_Bookings_SSIS.sln` in Visual Studio with the *SQL Server Integration Services Projects* extension installed, and execute the package.
3. **Report** — open `Power_BI/Hotel_Bookings_Analytics.pbix` in Power BI Desktop and refresh.

The package is **repeatable**: it clears staging before loading, loads dimensions before the fact table, routes rejected rows to an error table instead of discarding them, and records every run in an audit table — so re-running never duplicates data.

---

## Report pages

| Page | Purpose |
|---|---|
| **Overview** | KPI cards, booking trend by month, revenue by hotel and market segment |
| **Booking Analysis** | Cancellations by category, customer type breakdown, seasonality |
| **Revenue & Guests** | Revenue by hotel and segment, guests and nights, lead time, **What-If ADR analysis** |
| **Key Insights** | Written findings backed by the visuals |

---

## Team

| # | Name | Student ID |
|---|---|---|
| 1 | Mohamed Essam Sadik Abdelhamid | 931260080 |
| 2 | Mohamed Hussein Gomaa Hussein | 931260079 |
| 3 | Abdallah Hamada Thabet Ahmed | 931240206 |
| 4 | Abdelaziz Ahmed Aziz Sanousi | 931240204 |
| 5 | Basant Saleh Abdelsayed Riad *(Team Leader)* | 931240084 |
| 6 | Omar Khaled Ahmed Mohamed | 931240228 |
