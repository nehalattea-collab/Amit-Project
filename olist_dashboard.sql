/* Olist delivery dashboard - SQL Server 2017 or later (T-SQL)
   1. Unzip the project to C:\Olist_Dashboard, or change the two file paths in section 2.
   2. Open this file in SSMS and press F5. It creates the database, loads the data,
      creates one view per dashboard visual, then prints every result.
   Rerunning is safe: it only replaces its own two tables and its views. */

/* ---------- 1. Database and tables ---------- */
IF DB_ID('OlistDelivery') IS NULL CREATE DATABASE OlistDelivery;
GO
USE OlistDelivery;
GO
DROP TABLE IF EXISTS dbo.orders;
DROP TABLE IF EXISTS dbo.dim_state;
GO
CREATE TABLE dbo.dim_state (
    state_code CHAR(2)      NOT NULL PRIMARY KEY,
    state_name NVARCHAR(50) NOT NULL,
    region     NVARCHAR(20) NOT NULL
);
CREATE TABLE dbo.orders (
    order_id                      CHAR(32)      NOT NULL PRIMARY KEY,
    customer_id                   CHAR(32)      NOT NULL,
    customer_unique_id            CHAR(32)      NOT NULL,
    order_status                  VARCHAR(20)   NOT NULL,
    purchase_date                 DATE          NOT NULL,
    order_purchase_timestamp      DATETIME2(0)  NOT NULL,
    order_approved_at             DATETIME2(0)  NULL,
    order_delivered_carrier_date  DATETIME2(0)  NULL,
    order_delivered_customer_date DATETIME2(0)  NULL,
    order_estimated_delivery_date DATE          NOT NULL,
    approval_check                VARCHAR(30)   NOT NULL,
    delivery_performance          VARCHAR(20)   NOT NULL,
    delay_days                    INT           NULL,
    delivery_days                 INT           NULL,
    delay_bucket                  VARCHAR(20)   NULL,
    delay_bucket_sort             INT           NULL,
    customer_city                 NVARCHAR(100) NOT NULL,
    customer_state                CHAR(2)       NOT NULL REFERENCES dbo.dim_state (state_code)
);
GO

/* ---------- 2. Load the CSV files ---------- */
BULK INSERT dbo.dim_state FROM 'C:\Olist_Dashboard\data\dim_state.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001', ROWTERMINATOR = '0x0a');
BULK INSERT dbo.orders FROM 'C:\Olist_Dashboard\data\orders_clean.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001', ROWTERMINATOR = '0x0a', TABLOCK);
GO

/* ---------- 3. Data checks: every number should be 0 except total_rows (99441) ---------- */
SELECT
    COUNT(*) AS total_rows,
    SUM(CASE WHEN delivery_performance = 'Late'
              AND CAST(order_delivered_customer_date AS DATE) <= order_estimated_delivery_date THEN 1 ELSE 0 END) AS late_but_on_time,
    SUM(CASE WHEN delivery_performance <> 'Late'
              AND CAST(order_delivered_customer_date AS DATE) > order_estimated_delivery_date THEN 1 ELSE 0 END) AS not_flagged_late,
    SUM(CASE WHEN order_delivered_customer_date < order_purchase_timestamp THEN 1 ELSE 0 END) AS delivered_before_purchase
FROM dbo.orders;
GO

/* ---------- 4. One view per dashboard visual ---------- */
-- KPI cards
CREATE OR ALTER VIEW dbo.vw_kpi AS
SELECT
    COUNT(*) AS total_orders,
    SUM(CASE WHEN delivery_performance = 'Late' THEN 1 ELSE 0 END) AS late_orders,
    100.0 * SUM(CASE WHEN delivery_performance = 'Late' THEN 1 ELSE 0 END) / COUNT(*) AS late_rate_pct,
    AVG(1.0 * delivery_days) AS avg_delivery_days,
    AVG(CASE WHEN delivery_performance = 'Late' THEN 1.0 * delay_days END) AS avg_days_late,
    SUM(CASE WHEN order_delivered_customer_date IS NULL THEN 1 ELSE 0 END) AS not_delivered,
    COUNT(DISTINCT customer_unique_id) AS unique_customers
FROM dbo.orders;
GO
-- Orders and late rate per month (full months only)
CREATE OR ALTER VIEW dbo.vw_monthly AS
SELECT
    DATEFROMPARTS(YEAR(purchase_date), MONTH(purchase_date), 1) AS month_start,
    COUNT(*) AS total_orders,
    SUM(CASE WHEN delivery_performance = 'Late' THEN 1 ELSE 0 END) AS late_orders,
    100.0 * SUM(CASE WHEN delivery_performance = 'Late' THEN 1 ELSE 0 END) / COUNT(*) AS late_rate_pct
FROM dbo.orders
WHERE purchase_date >= '2017-01-01' AND purchase_date < '2018-09-01'
GROUP BY DATEFROMPARTS(YEAR(purchase_date), MONTH(purchase_date), 1);
GO
-- State table, late-rate ranking and slowest-delivery ranking
CREATE OR ALTER VIEW dbo.vw_state AS
SELECT
    s.state_code, s.state_name, s.region,
    COUNT(*) AS total_orders,
    SUM(CASE WHEN o.delivery_performance = 'Late' THEN 1 ELSE 0 END) AS late_orders,
    100.0 * SUM(CASE WHEN o.delivery_performance = 'Late' THEN 1 ELSE 0 END) / COUNT(*) AS late_rate_pct,
    AVG(1.0 * o.delivery_days) AS avg_delivery_days,
    AVG(CASE WHEN o.delivery_performance = 'Late' THEN 1.0 * o.delay_days END) AS avg_days_late
FROM dbo.orders AS o
JOIN dbo.dim_state AS s ON s.state_code = o.customer_state
GROUP BY s.state_code, s.state_name, s.region;
GO
-- Cities. Grouped with the state because 163 city names exist in more than one state
CREATE OR ALTER VIEW dbo.vw_city AS
SELECT
    customer_city, customer_state,
    COUNT(*) AS total_orders,
    SUM(CASE WHEN delivery_performance = 'Late' THEN 1 ELSE 0 END) AS late_orders,
    100.0 * SUM(CASE WHEN delivery_performance = 'Late' THEN 1 ELSE 0 END) / COUNT(*) AS late_rate_pct
FROM dbo.orders
GROUP BY customer_city, customer_state;
GO
-- How late are late orders?
CREATE OR ALTER VIEW dbo.vw_delay_bucket AS
SELECT
    delay_bucket_sort, delay_bucket,
    COUNT(*) AS late_orders,
    100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS share_pct
FROM dbo.orders
WHERE delivery_performance = 'Late'
GROUP BY delay_bucket_sort, delay_bucket;
GO
-- Delivery result
CREATE OR ALTER VIEW dbo.vw_performance AS
SELECT
    delivery_performance,
    COUNT(*) AS total_orders,
    100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS share_pct
FROM dbo.orders
GROUP BY delivery_performance;
GO
-- Order status and missing approval dates
CREATE OR ALTER VIEW dbo.vw_status AS
SELECT
    order_status,
    COUNT(*) AS total_orders,
    SUM(CASE WHEN approval_check = 'Missing Approval Date' THEN 1 ELSE 0 END) AS missing_approval
FROM dbo.orders
GROUP BY order_status;
GO

/* ---------- 5. Dashboard results ---------- */
SELECT * FROM dbo.vw_kpi;
SELECT * FROM dbo.vw_monthly ORDER BY month_start;
SELECT TOP (10) state_name, total_orders, late_orders, late_rate_pct FROM dbo.vw_state WHERE total_orders >= 100 ORDER BY late_rate_pct DESC;
SELECT TOP (10) state_name, total_orders, avg_delivery_days FROM dbo.vw_state WHERE total_orders >= 100 ORDER BY avg_delivery_days DESC;
SELECT TOP (10) * FROM dbo.vw_city ORDER BY late_orders DESC;
SELECT * FROM dbo.vw_delay_bucket ORDER BY delay_bucket_sort;
SELECT * FROM dbo.vw_performance ORDER BY total_orders DESC;
SELECT * FROM dbo.vw_status ORDER BY total_orders DESC;
SELECT * FROM dbo.vw_state ORDER BY total_orders DESC;
