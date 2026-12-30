"""Olist delivery dashboard.

Reads   ../data/Project_Cleaned_Data.xlsx  (sheets All_Orders and Customers)
Writes  ../data/orders_clean.csv, ../data/dim_state.csv   (used by SQL Server and Power BI)
        olist_dashboard.html                              (interactive dashboard, works offline)

Setup:  pip install pandas openpyxl plotly
Run:    python olist_dashboard.py
"""
import json
from pathlib import Path

import numpy as np
import pandas as pd
from plotly.offline import get_plotlyjs

HERE = Path(__file__).resolve().parent
DATA = HERE.parent / "data"
TREND_START, TREND_END = "2017-01", "2018-08"  # months outside this range are partial
BUCKETS = ["1-3 days", "4-7 days", "8-14 days", "15-30 days", "31+ days"]

STATES = pd.DataFrame(
    [
        ("AC", "Acre", "North"), ("AM", "Amazonas", "North"), ("AP", "Amapá", "North"),
        ("PA", "Pará", "North"), ("RO", "Rondônia", "North"), ("RR", "Roraima", "North"),
        ("TO", "Tocantins", "North"), ("AL", "Alagoas", "Northeast"), ("BA", "Bahia", "Northeast"),
        ("CE", "Ceará", "Northeast"), ("MA", "Maranhão", "Northeast"), ("PB", "Paraíba", "Northeast"),
        ("PE", "Pernambuco", "Northeast"), ("PI", "Piauí", "Northeast"),
        ("RN", "Rio Grande do Norte", "Northeast"), ("SE", "Sergipe", "Northeast"),
        ("DF", "Distrito Federal", "Central-West"), ("GO", "Goiás", "Central-West"),
        ("MS", "Mato Grosso do Sul", "Central-West"), ("MT", "Mato Grosso", "Central-West"),
        ("ES", "Espírito Santo", "Southeast"), ("MG", "Minas Gerais", "Southeast"),
        ("RJ", "Rio de Janeiro", "Southeast"), ("SP", "São Paulo", "Southeast"),
        ("PR", "Paraná", "South"), ("RS", "Rio Grande do Sul", "South"), ("SC", "Santa Catarina", "South"),
    ],
    columns=["state_code", "state_name", "region"],
)


def load():
    sheets = pd.read_excel(DATA / "Project_Cleaned_Data.xlsx", sheet_name=["All_Orders", "Customers"])
    df = sheets["All_Orders"].merge(
        sheets["Customers"][["customer_id", "customer_unique_id"]],
        on="customer_id", how="left", validate="one_to_one",
    )
    df = df.rename(columns={
        "Purchase Approval Check": "approval_check",
        "Delivery Delay Days": "delay_days",
        "Delivery Performance": "delivery_performance",
    })
    purchased = df["order_purchase_timestamp"].dt.normalize()
    delivered = df["order_delivered_customer_date"].dt.normalize()
    df["purchase_date"] = purchased.dt.date
    df["delivery_days"] = (delivered - purchased).dt.days.astype("Int64")
    df["delay_days"] = df["delay_days"].astype("Int64")
    df["order_estimated_delivery_date"] = df["order_estimated_delivery_date"].dt.date

    late = df["delivery_performance"].eq("Late")
    bucket = pd.cut(df["delay_days"].where(late).astype("float"), [0, 3, 7, 14, 30, np.inf], labels=BUCKETS)
    df["delay_bucket"] = bucket.astype("object")
    df["delay_bucket_sort"] = (bucket.cat.codes + 1).where(late).astype("Int64")

    # Self-check: stop if the source file breaks an assumption the dashboard relies on.
    assert df["order_id"].is_unique
    assert df["customer_unique_id"].notna().all()
    assert df["customer_state"].isin(STATES["state_code"]).all()
    assert (late == (delivered > pd.to_datetime(df["order_estimated_delivery_date"]))).all()

    return df[[
        "order_id", "customer_id", "customer_unique_id", "order_status", "purchase_date",
        "order_purchase_timestamp", "order_approved_at", "order_delivered_carrier_date",
        "order_delivered_customer_date", "order_estimated_delivery_date", "approval_check",
        "delivery_performance", "delay_days", "delivery_days", "delay_bucket", "delay_bucket_sort",
        "customer_city", "customer_state",
    ]]


def build_payload(df):
    """Pre-aggregate so the page can filter 99k orders instantly in the browser."""
    d = df.assign(
        month=df["order_purchase_timestamp"].dt.strftime("%Y-%m"),
        year=df["order_purchase_timestamp"].dt.year,
        late=df["delivery_performance"].eq("Late").astype(int),
        done=df["delivery_days"].notna().astype(int),
        missing=df["approval_check"].eq("Missing Approval Date").astype(int),
        days=df["delivery_days"].fillna(0).astype(int),
        late_days=df["delay_days"].where(df["delivery_performance"].eq("Late"), 0).astype(int),
        n=1,
    )

    def cube(frame, keys, sums):
        return frame.groupby(keys)[sums].sum().reset_index().values.tolist()

    return {
        "states": STATES.values.tolist(),
        "buckets": BUCKETS,
        "trend": [TREND_START, TREND_END],
        "main": cube(d, ["month", "customer_state"], ["n", "late", "done", "days", "late_days"]),
        "city": cube(d, ["year", "customer_state", "customer_city"], ["n", "late"]),
        "status": cube(d, ["year", "customer_state", "order_status"], ["n", "missing"]),
        "delay": cube(d[d["late"] == 1], ["year", "customer_state", "delay_bucket"], ["n"]),
        "perf": cube(d, ["year", "customer_state", "delivery_performance"], ["n"]),
    }


def main():
    df = load()
    csv = dict(index=False, encoding="utf-8", lineterminator="\n")
    df.to_csv(DATA / "orders_clean.csv", date_format="%Y-%m-%d %H:%M:%S", **csv)
    STATES.to_csv(DATA / "dim_state.csv", **csv)

    page = (HERE / "template.html").read_text(encoding="utf-8")
    page = page.replace("/*DATA*/", json.dumps(build_payload(df), ensure_ascii=False).replace("</", "<\\/"))
    page = page.replace("/*PLOTLY*/", get_plotlyjs())
    (HERE / "olist_dashboard.html").write_text(page, encoding="utf-8")

    late = df["delivery_performance"].eq("Late")
    print(f"Total orders        {len(df):,}")
    print(f"Late orders         {late.sum():,}")
    print(f"Late rate           {late.mean():.2%}")
    print(f"Avg delivery days   {df['delivery_days'].mean():.2f}")
    print(f"Avg days late       {df.loc[late, 'delay_days'].mean():.2f}")
    print(f"Not delivered       {df['delivery_days'].isna().sum():,}")
    print("Saved", HERE / "olist_dashboard.html")


if __name__ == "__main__":
    main()
