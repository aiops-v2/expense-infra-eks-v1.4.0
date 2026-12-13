# D09: Slow query through the app

**Owner:** expense

## Break

```bash
drills/db/debug-endpoints.sh on
drills/db/drill-curl.sh "/api/debug/slow-query?seconds=2" 20
```

## Watch

| Signal | Where | Expected |
| --- | --- | --- |
| backend p99 up, exemplar dots ~2 s | Expense / Request journey -> Exemplars | |
| backend line `db_ms` ~2000 | `{namespace="expense", container="backend"} \| json \| db_ms > 1500` | |
| slow-log entry **with** `traceparent='00-<trace id>-...'` | Expense / MySQL -> Slow query log | |
| trace: backend -> mysql2 `SELECT SLEEP(?)` 2 s | exemplar -> View trace | |
| alerts | `MySQLSlowQueryLogged`; `BackendDBTimeHigh` if it runs long enough | #expense-alerts |

## Explain

Exemplar -> trace -> the slow-log entry of **that** request (TraceID (SQL) link, or search the
slow log for the trace id). sqlcommenter is what joins the database's own log to the trace.

## Undo

Done when the calls end; `drills/db/debug-endpoints.sh off`.
