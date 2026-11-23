/* =====================================================================
   T-SQL Analytical Portfolio: Healthcare / Medicare Advantage
   Arif Jamal | github.com/arifrjamal/tsql-analytical-portfolio
   ---------------------------------------------------------------------
   I use T-SQL to translate business questions into actionable insights
   through performance analysis, trend evaluation, and root cause
   investigation. The following examples demonstrate three common
   business challenges in Medicare Advantage and healthcare operations:
     1. HEDIS gap closure: Which PCPs lead each region in closing care gaps?
     2. Claims timeliness: Which processing sites are slipping on the
        30-day prompt-payment SLA?
     3. Medical cost: When costs rise, is it more visits, higher cost per
        visit, or both?

   These are generic examples, not an exhaustive list of the analyses I
   perform. Real plan data, measure specifications, and business rules
   vary by organization, so each query would be adapted to the actual
   data and requirements. All tables and data are made up.

   Microsoft SQL Server (T-SQL). Each section runs on its own.
   ===================================================================== */

/* =====================================================================
   1. Top-N Provider Performance: HEDIS Gap Closure by Region
   ---------------------------------------------------------------------
   Business question:
     For a chosen HEDIS measure and measurement year, which five PCPs in
     each region have the highest gap closure rate, and what share of the
     region's closed gaps does each account for?

   Approach:
     - One row per member: a member counts as closed if any record shows
       the gap closed, and drops out of the denominator if any record shows
       a valid exclusion (e.g., hospice, frailty, advanced illness).
     - Calculate numerator, denominator, and closure rate per PCP.
     - Require a minimum denominator so small panels don't top the ranks.
     - Rank PCPs within each region; ties share a rank.

   Assumed table (illustrative, all data made up):
     MeasureGaps(Member_ID, PCP_ID, Region, Measure_Code,
                 Measurement_Year, Gap_Status, Closed_Date)
     Gap_Status values: 'Open', 'Closed', 'Excluded'
     Each member is attributed to one PCP per measurement year.
   ===================================================================== */

DECLARE @MeasureCode     VARCHAR(10) = 'CBP',  -- Controlling High Blood Pressure
        @MeasurementYear INT         = 2026,
        @MinDenominator  INT         = 30,     -- smallest panel to rank
        @TopN            INT         = 5;

-- Step 1: One row per member, with closed and excluded flags
WITH MemberStatus AS (
    SELECT Member_ID, PCP_ID, Region,
           MAX(CASE WHEN Gap_Status = 'Closed'   THEN 1 ELSE 0 END) AS IsClosed,
           MAX(CASE WHEN Gap_Status = 'Excluded' THEN 1 ELSE 0 END) AS IsExcluded
    FROM MeasureGaps
    WHERE Measure_Code     = @MeasureCode
      AND Measurement_Year = @MeasurementYear
      AND PCP_ID     IS NOT NULL
      AND Gap_Status IS NOT NULL
    GROUP BY Member_ID, PCP_ID, Region
),
-- Step 2: Numerator, denominator, and closure rate per PCP
PCPRates AS (
    SELECT Region, PCP_ID,
           COUNT(*)      AS Denominator,
           SUM(IsClosed) AS Numerator,
           1.0 * SUM(IsClosed) / COUNT(*) AS ClosureRate
    FROM MemberStatus
    WHERE IsExcluded = 0
    GROUP BY Region, PCP_ID
    HAVING COUNT(*) >= @MinDenominator
),
-- Step 3: Rank within region and calculate each PCP's share of closed gaps
Ranked AS (
    SELECT Region, PCP_ID, Denominator, Numerator,
           CONVERT(DECIMAL(5,2), 100.0 * ClosureRate) AS ClosureRatePct,
           DENSE_RANK() OVER (
               PARTITION BY Region
               ORDER BY ClosureRate DESC
           ) AS RateRank,
           CONVERT(DECIMAL(5,2),
               100.0 * Numerator /
               NULLIF(SUM(Numerator) OVER (PARTITION BY Region), 0)
           ) AS RegionClosedSharePct
    FROM PCPRates
)
-- Step 4: Keep the top ranks (ties can return more than five)
SELECT Region, PCP_ID, Denominator, Numerator,
       ClosureRatePct, RateRank, RegionClosedSharePct
FROM Ranked
WHERE RateRank <= @TopN
ORDER BY Region, RateRank, PCP_ID;

/* Business application:
     Identifies high-performing PCPs whose outreach and workflows can be
     shared with lower performers, and shows where closed gaps are
     concentrated. Share is calculated across PCPs that meet the minimum
     panel size. Before acting on the rankings, check whether a top PCP's
     rate depends on supplemental data that other offices don't submit.
     That points to a data-capture fix rather than a care difference. */

GO


/* =====================================================================
   2. Month-over-Month Claims Timeliness (SLA) Trend
   ---------------------------------------------------------------------
   Business question:
     Which claims processing sites saw their prompt-payment rate drop
     (clean claims paid within 30 days of receipt), and by how many
     percentage points?

   Approach:
     - Clean the data: one row per clean claim (earliest paid date if the
       claim appears more than once), with missing sites and dates removed.
     - Leave out months whose claims haven't had the full 30-day window
       yet, so recent months don't show a false drop.
     - Calculate the monthly SLA rate per site; unpaid claims past 30 days
       count as missed.
     - Give every site a row for every month, compare each month with the
       one before, and show only the declines.

   Assumed table (illustrative, all data made up):
     Claims(Claim_ID, Processing_Site, Received_Date, Paid_Date,
            Clean_Claim_Flag)
   ===================================================================== */

DECLARE @AsOfDate DATE = '2026-06-30',   -- date the data was pulled
        @SLADays  INT  = 30;

-- Last receipt date whose claims have had the full SLA window
DECLARE @Cutoff DATE = DATEADD(DAY, -@SLADays, @AsOfDate);

-- Exclusive end: first day after the last complete month on or before the cutoff
DECLARE @EndMonth DATE =
    CASE WHEN @Cutoff = EOMONTH(@Cutoff)
         THEN DATEADD(DAY, 1, @Cutoff)
         ELSE DATEFROMPARTS(YEAR(@Cutoff), MONTH(@Cutoff), 1)
    END;

-- Step 1: One row per clean claim
WITH CleanClaims AS (
    SELECT Claim_ID, Processing_Site, Received_Date,
           MIN(Paid_Date) AS Paid_Date
    FROM Claims
    WHERE Clean_Claim_Flag = 1
      AND Processing_Site IS NOT NULL
      AND Received_Date   IS NOT NULL
      AND Received_Date   < @EndMonth
    GROUP BY Claim_ID, Processing_Site, Received_Date
),
-- Step 2: Claim counts and claims paid within the SLA, per site and month
MonthlySLA AS (
    SELECT Processing_Site,
           DATEFROMPARTS(YEAR(Received_Date), MONTH(Received_Date), 1) AS ReceivedMonth,
           COUNT(*) AS CleanClaims,
           SUM(CASE WHEN Paid_Date IS NOT NULL
                     AND DATEDIFF(DAY, Received_Date, Paid_Date) <= @SLADays
                    THEN 1 ELSE 0 END) AS PaidWithinSLA
    FROM CleanClaims
    GROUP BY Processing_Site,
             DATEFROMPARTS(YEAR(Received_Date), MONTH(Received_Date), 1)
),
-- Step 3: Every site gets every month (a month with no claims has no rate)
AllMonths AS (
    SELECT S.Processing_Site, M.ReceivedMonth,
           COALESCE(D.CleanClaims, 0)   AS CleanClaims,
           COALESCE(D.PaidWithinSLA, 0) AS PaidWithinSLA,
           100.0 * D.PaidWithinSLA / NULLIF(D.CleanClaims, 0) AS SLARatePct
    FROM (SELECT DISTINCT Processing_Site FROM MonthlySLA) AS S
    CROSS JOIN (SELECT DISTINCT ReceivedMonth FROM MonthlySLA) AS M
    LEFT JOIN MonthlySLA D
           ON D.Processing_Site = S.Processing_Site
          AND D.ReceivedMonth   = M.ReceivedMonth
),
-- Step 4: Prior month's rate
SLATrend AS (
    SELECT Processing_Site, ReceivedMonth, CleanClaims, PaidWithinSLA,
           SLARatePct,
           LAG(SLARatePct) OVER (
               PARTITION BY Processing_Site
               ORDER BY ReceivedMonth
           ) AS PriorSLARatePct
    FROM AllMonths
)
-- Step 5: Show declines only, largest first
SELECT Processing_Site, ReceivedMonth, CleanClaims, PaidWithinSLA,
       CONVERT(DECIMAL(5,2), PriorSLARatePct)              AS PriorSLARatePct,
       CONVERT(DECIMAL(5,2), SLARatePct)                   AS SLARatePct,
       CONVERT(DECIMAL(6,2), SLARatePct - PriorSLARatePct) AS ChangePctPoints
FROM SLATrend
WHERE PriorSLARatePct IS NOT NULL
  AND SLARatePct < PriorSLARatePct
ORDER BY ChangePctPoints, Processing_Site;

/* Business application:
     Flags sites slipping on prompt-payment performance before the drop
     turns into a compliance issue or a provider-abrasion problem. A month
     with no claims shows no rate, so the next month is not compared.
     Check that first: a site with no claims usually means a missing data
     feed or a routing change, not perfect performance. Small sites can
     swing several points on a handful of claims, so read the change
     alongside CleanClaims. */

GO


/* =====================================================================
   3. Root-Cause Investigation: Rising Medical Cost
   ---------------------------------------------------------------------
   Business question:
     When a facility's monthly paid medical cost rises, is it driven by
     more visits (utilization), higher paid cost per visit (unit cost),
     or both, and how many dollars does each explain?

   Approach:
     - Clean the data: remove duplicate claim lines and missing amounts,
       then roll lines up to one row per claim (one claim = one visit).
     - Leave out recent service months that are still in claims run-out,
       so late-arriving claims don't distort the trend.
     - Total visits and paid cost by facility and month, compare each month
       with the prior month, and split every dollar of increase into
       dollars from more visits and dollars from higher cost per visit.
       The two always add up to the total increase.

   Assumed table (illustrative, all data made up):
     ClaimLines(Claim_ID, Line_Number, Facility_ID, Service_Date,
                Paid_Amount)
   ===================================================================== */

DECLARE @EndDate DATE = '2026-04-01';  -- exclusive; leaves out months still in ~90-day run-out

-- Step 1: Remove duplicate lines, then one row per claim (visit)
WITH CleanClaims AS (
    SELECT Claim_ID, Facility_ID,
           MIN(Service_Date) AS Service_Date,
           SUM(Paid_Amount)  AS Paid_Amount
    FROM (SELECT DISTINCT Claim_ID, Line_Number, Facility_ID,
                          Service_Date, Paid_Amount
          FROM ClaimLines
          WHERE Paid_Amount  IS NOT NULL
            AND Facility_ID  IS NOT NULL
            AND Service_Date < @EndDate) AS DedupedLines
    GROUP BY Claim_ID, Facility_ID
),
-- Step 2: Visits and paid cost per facility and month
MonthlyMetrics AS (
    SELECT Facility_ID,
           DATEFROMPARTS(YEAR(Service_Date), MONTH(Service_Date), 1) AS ServiceMonth,
           COUNT(*)         AS Visits,
           SUM(Paid_Amount) AS TotalPaid
    FROM CleanClaims
    GROUP BY Facility_ID,
             DATEFROMPARTS(YEAR(Service_Date), MONTH(Service_Date), 1)
),
-- Step 3: Every facility gets every month (no visits = 0)
AllMonths AS (
    SELECT F.Facility_ID, M.ServiceMonth,
           COALESCE(S.Visits, 0)    AS Visits,
           COALESCE(S.TotalPaid, 0) AS TotalPaid
    FROM (SELECT DISTINCT Facility_ID FROM MonthlyMetrics) AS F
    CROSS JOIN (SELECT DISTINCT ServiceMonth FROM MonthlyMetrics) AS M
    LEFT JOIN MonthlyMetrics S
           ON S.Facility_ID  = F.Facility_ID
          AND S.ServiceMonth = M.ServiceMonth
),
-- Step 4: Prior-month measures
Comparison AS (
    SELECT Facility_ID, ServiceMonth, Visits, TotalPaid,
           LAG(TotalPaid) OVER (PARTITION BY Facility_ID ORDER BY ServiceMonth) AS PriorPaid,
           LAG(Visits)    OVER (PARTITION BY Facility_ID ORDER BY ServiceMonth) AS PriorVisits
    FROM AllMonths
),
-- Step 5: Keep the increases and calculate dollars from more visits
Increases AS (
    SELECT Facility_ID, ServiceMonth, PriorPaid, TotalPaid,
           PriorVisits, Visits,
           TotalPaid - PriorPaid AS CostChange,
           CONVERT(DECIMAL(14,2),
               CASE WHEN PriorVisits = 0
                    THEN TotalPaid - PriorPaid          -- no prior visits: all from volume
                    ELSE (Visits - PriorVisits) * PriorPaid / PriorVisits
               END) AS FromVisitVolume
    FROM Comparison
    WHERE PriorPaid IS NOT NULL
      AND TotalPaid > PriorPaid
)
-- Step 6: The rest comes from higher cost per visit; label the driver
SELECT Facility_ID, ServiceMonth, PriorPaid, TotalPaid, CostChange,
       PriorVisits, Visits,
       FromVisitVolume,
       CostChange - FromVisitVolume AS FromCostPerVisit,
       CASE
           WHEN FromVisitVolume > 0 AND CostChange - FromVisitVolume > 0
               THEN 'Utilization and Unit Cost Increase'
           WHEN FromVisitVolume > 0
               THEN 'Utilization Increase'
           ELSE 'Unit Cost Increase'
       END AS PotentialDriver
FROM Increases
ORDER BY CostChange DESC, Facility_ID;

/* Business application:
     Tells utilization management and network teams where to look. A
     utilization increase points to care management, referral patterns,
     or a membership shift; a unit-cost increase points to contract rates,
     coding intensity, or a move to higher-acuity services. For a fair
     comparison across facilities, divide by member months (PMPM) when
     attributed membership changes from month to month. */

GO


