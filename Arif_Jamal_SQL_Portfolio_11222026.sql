/* ============================================================
   Arif Jamal | T-SQL Analytical Portfolio
   From Business Questions to Actionable Insights | Microsoft SQL Server

   I use T-SQL to translate business questions into actionable
   insights through performance analysis, trend evaluation, and
   root cause investigation. My approach involves understanding
   the underlying data, developing SQL queries, validating results,
   and identifying findings that support informed business decisions.

   The following examples demonstrate three common business
   questions using illustrative datasets (all data is made up).

   These are generic examples of common business problems. They
   demonstrate technical skills that apply across industries, and
   are not meant to suggest that my skills are limited to any
   particular domain.

   1. Top performers: Who are the top revenue performers in each
      region, and what share of regional revenue does each contribute?
   2. Trend evaluation: Which facilities have declining revenue,
      and how significant are the changes?
   3. Root cause: Is a decline tied to fewer sales, lower average
      revenue per sale, or both, and how many dollars does each explain?

   HOW TO RUN: create a practice database first (CREATE DATABASE
   PortfolioPractice;), select it in the toolbar dropdown, then
   run the steps in order. Cleanup is the last step.
   ============================================================ */

-- STEP 0 of 4: Setup. Run this first. All data is made up.
-- Rebuilds the Sales table every time, so it is safe to re-run.

IF OBJECT_ID('dbo.Sales', 'U') IS NOT NULL DROP TABLE dbo.Sales;
GO

CREATE TABLE dbo.Sales (
    Facility_ID  INT,
    Employee_ID  INT,
    Region       VARCHAR(20),
    Sales_Date   DATE,
    Sales_Amount DECIMAL(10,2)
);
GO

INSERT INTO dbo.Sales (Facility_ID, Employee_ID, Region, Sales_Date, Sales_Amount) VALUES
-- Facility 1 (West)
(1,101,'West','2026-01-05',400),(1,101,'West','2026-01-12',600),(1,102,'West','2026-01-19',500),(1,102,'West','2026-01-26',500),
(1,101,'West','2026-02-09',500),(1,102,'West','2026-02-23',500),
(1,101,'West','2026-03-04',400),(1,101,'West','2026-03-11',600),(1,102,'West','2026-03-18',500),(1,102,'West','2026-03-25',700),
(1,101,'West','2026-04-06',500),(1,101,'West','2026-04-13',600),(1,102,'West','2026-04-20',500),(1,102,'West','2026-04-27',600),
-- Facility 2 (West)
(2,103,'West','2026-01-06',500),(2,103,'West','2026-01-13',500),(2,104,'West','2026-01-20',500),(2,104,'West','2026-01-27',500),
(2,103,'West','2026-02-03',500),(2,103,'West','2026-02-10',500),(2,104,'West','2026-02-17',500),(2,104,'West','2026-02-24',500),
(2,103,'West','2026-03-03',300),(2,103,'West','2026-03-10',300),(2,104,'West','2026-03-17',300),(2,104,'West','2026-03-24',300),
(2,103,'West','2026-04-07',400),(2,103,'West','2026-04-14',400),(2,104,'West','2026-04-21',400),(2,104,'West','2026-04-28',400),
-- Facility 3 (East): no sales at all in March
(3,105,'East','2026-01-07',600),(3,105,'East','2026-01-14',600),(3,106,'East','2026-01-21',600),(3,106,'East','2026-01-28',600),
(3,105,'East','2026-02-04',500),(3,105,'East','2026-02-18',500),(3,106,'East','2026-02-11',400),
(3,105,'East','2026-04-02',500),(3,105,'East','2026-04-16',500),(3,106,'East','2026-04-09',500),(3,106,'East','2026-04-23',500),
-- Deliberate data problems
(1,101,'West','2026-01-05',400),   -- duplicate of the first row
(2,103,'West','2026-02-17',NULL),  -- missing sales amount
-- Unfinished month (May 1 to 6)
(1,101,'West','2026-05-04',500),(2,103,'West','2026-05-05',400),(3,105,'East','2026-05-06',500);
GO

-- Quick check: this should return 46
SELECT COUNT(*) AS TotalRows FROM dbo.Sales;
GO
GO

-- STEP 1 of 4: Top-N Performance and Revenue Segmentation
-- Run after 0_setup_sample_data.sql.
-- Business question: Who are the top five revenue performers within each
-- region for a chosen period, and what percentage of regional revenue
-- does each contribute?

DECLARE @StartDate DATE = '2026-01-01',
        @EndDate   DATE = '2026-05-01',  -- exclusive
        @TopN      INT  = 5;

-- Step 1: Clean the data (remove missing amounts and duplicates) for the period
WITH CleanSales AS (
    SELECT DISTINCT Facility_ID, Employee_ID, Region, Sales_Date, Sales_Amount
    FROM Sales
    WHERE Sales_Amount IS NOT NULL
      AND Sales_Date >= @StartDate
      AND Sales_Date <  @EndDate
),
-- Step 2: Total revenue per employee
EmployeeRevenue AS (
    SELECT Region, Employee_ID,
           SUM(Sales_Amount) AS TotalRevenue
    FROM CleanSales
    GROUP BY Region, Employee_ID
),
-- Step 3: Rank within each region and calculate each employee's share
Ranked AS (
    SELECT Region, Employee_ID, TotalRevenue,
           DENSE_RANK() OVER (
               PARTITION BY Region
               ORDER BY TotalRevenue DESC
           ) AS RevenueRank,
           CONVERT(DECIMAL(10,2),
               100.0 * TotalRevenue /
               NULLIF(SUM(TotalRevenue) OVER (
                   PARTITION BY Region
               ), 0)
           ) AS RegionRevenuePct
    FROM EmployeeRevenue
)
-- Step 4: Keep the top ranks (ties can return more than five)
SELECT Region, Employee_ID, TotalRevenue, RevenueRank, RegionRevenuePct
FROM Ranked
WHERE RevenueRank <= @TopN
ORDER BY Region, RevenueRank, Employee_ID;
GO

-- STEP 2 of 4: Month-over-Month Revenue Trend Analysis
-- Run after 0_setup_sample_data.sql.
-- Business question: Which facilities are experiencing revenue declines,
-- and how significant are the changes?

DECLARE @EndDate DATE = '2026-05-01';  -- leaves out the unfinished month

-- Step 1: Total revenue per facility and month (after cleaning)
WITH MonthlyRevenue AS (
    SELECT Facility_ID,
           DATEFROMPARTS(YEAR(Sales_Date), MONTH(Sales_Date), 1) AS SalesMonth,
           SUM(Sales_Amount) AS Revenue
    FROM (SELECT DISTINCT Facility_ID, Employee_ID, Region, Sales_Date, Sales_Amount
          FROM Sales
          WHERE Sales_Amount IS NOT NULL
            AND Sales_Date < @EndDate) AS CleanSales
    GROUP BY Facility_ID,
             DATEFROMPARTS(YEAR(Sales_Date), MONTH(Sales_Date), 1)
),
-- Step 2: Give every facility a row for every month (no sales = 0)
AllMonths AS (
    SELECT F.Facility_ID, M.SalesMonth,
           COALESCE(S.Revenue, 0) AS Revenue
    FROM (SELECT DISTINCT Facility_ID FROM Sales) AS F
    CROSS JOIN (SELECT DISTINCT SalesMonth FROM MonthlyRevenue) AS M
    LEFT JOIN MonthlyRevenue S
           ON S.Facility_ID = F.Facility_ID
          AND S.SalesMonth = M.SalesMonth
),
-- Step 3: Get the previous month's revenue
RevenueTrend AS (
    SELECT Facility_ID, SalesMonth, Revenue,
           LAG(Revenue) OVER (
               PARTITION BY Facility_ID
               ORDER BY SalesMonth
           ) AS PriorRevenue
    FROM AllMonths
)
-- Step 4: Show declines only, largest first
SELECT Facility_ID, SalesMonth, PriorRevenue, Revenue,
       Revenue - PriorRevenue AS RevenueChange,
       CONVERT(DECIMAL(10,2),
           100.0 * (Revenue - PriorRevenue) /
           NULLIF(PriorRevenue, 0)
       ) AS ChangePct
FROM RevenueTrend
WHERE PriorRevenue IS NOT NULL
  AND Revenue < PriorRevenue
ORDER BY ChangePct, Facility_ID;
GO

-- STEP 3 of 4: Root Cause Investigation: Revenue Decline
-- Run after 0_setup_sample_data.sql.
-- Business question: When a facility's revenue declines, is it associated
-- with lower transaction volume, lower average revenue per transaction,
-- or both, and how many dollars does each explain?

DECLARE @EndDate DATE = '2026-05-01';  -- leaves out the unfinished month

-- Step 1: Sales count and revenue per facility and month (after cleaning)
WITH MonthlyMetrics AS (
    SELECT Facility_ID,
           DATEFROMPARTS(YEAR(Sales_Date), MONTH(Sales_Date), 1) AS ServiceMonth,
           COUNT(*) AS Volume,
           SUM(Sales_Amount) AS TotalRevenue
    FROM (SELECT DISTINCT Facility_ID, Employee_ID, Region, Sales_Date, Sales_Amount
          FROM Sales
          WHERE Sales_Amount IS NOT NULL
            AND Sales_Date < @EndDate) AS CleanSales
    GROUP BY Facility_ID,
             DATEFROMPARTS(YEAR(Sales_Date), MONTH(Sales_Date), 1)
),
-- Step 2: Give every facility a row for every month (no sales = 0)
AllMonths AS (
    SELECT F.Facility_ID, M.ServiceMonth,
           COALESCE(S.Volume, 0)       AS Volume,
           COALESCE(S.TotalRevenue, 0) AS TotalRevenue
    FROM (SELECT DISTINCT Facility_ID FROM Sales) AS F
    CROSS JOIN (SELECT DISTINCT ServiceMonth FROM MonthlyMetrics) AS M
    LEFT JOIN MonthlyMetrics S
           ON S.Facility_ID = F.Facility_ID
          AND S.ServiceMonth = M.ServiceMonth
),
-- Step 3: Retrieve prior-month measures
Comparison AS (
    SELECT Facility_ID, ServiceMonth, Volume, TotalRevenue,
           LAG(TotalRevenue) OVER (
               PARTITION BY Facility_ID
               ORDER BY ServiceMonth
           ) AS PriorRevenue,
           LAG(Volume) OVER (
               PARTITION BY Facility_ID
               ORDER BY ServiceMonth
           ) AS PriorVolume
    FROM AllMonths
),
-- Step 4: Keep the declines and calculate dollars lost from fewer sales
Declines AS (
    SELECT Facility_ID, ServiceMonth, PriorRevenue, TotalRevenue,
           PriorVolume, Volume,
           TotalRevenue - PriorRevenue AS RevenueChange,
           CONVERT(DECIMAL(12,2),
               (Volume - PriorVolume) * PriorRevenue /
               NULLIF(PriorVolume, 0)
           ) AS LostFromVolume
    FROM Comparison
    WHERE PriorRevenue IS NOT NULL
      AND TotalRevenue < PriorRevenue
)
-- Step 5: The rest is lost from lower average revenue per sale; label the driver
SELECT Facility_ID, ServiceMonth, PriorRevenue, TotalRevenue, RevenueChange,
       PriorVolume, Volume, LostFromVolume,
       RevenueChange - LostFromVolume AS LostFromAvgRevenue,
       CASE
           WHEN LostFromVolume < 0
                AND RevenueChange - LostFromVolume < 0
                THEN 'Volume and Average Revenue Decline'
           WHEN LostFromVolume < 0
                THEN 'Volume Decline'
           ELSE 'Average Revenue Decline'
       END AS PotentialDriver
FROM Declines
ORDER BY RevenueChange, Facility_ID;
GO

-- STEP 4: Cleanup. Uncomment the next line when you are finished.
-- IF OBJECT_ID('dbo.Sales', 'U') IS NOT NULL DROP TABLE dbo.Sales;
