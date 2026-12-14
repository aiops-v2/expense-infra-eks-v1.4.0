# T1: The first trace

**Owner:** -

## Do

Add one expense in the browser (`https://expense.<domain>`). Then Grafana -> Explore -> **Tempo** ->
Search: Service Name `expense-frontend` (or TraceQL `{ resource.service.name = "expense-frontend" }`),
open the newest trace. Its root (nginx) span is named `/api/` for every API call: to find the add, search
TraceQL `{ resource.service.name = "expense-backend" && name = "POST /api/expenses" }`.

## Watch

| Look at | Expected |
| --- | --- |
| spans | nginx SERVER `/api/` (named after the nginx `location`, the same for every API call; seen live) -> backend SERVER `POST /api/expenses` -> `request handler - /api/expenses` -> mysql2 CLIENT spans (one per query) |
| span kinds and timing | SERVER / CLIENT / INTERNAL; children inside their parent's bar |
| attributes | `http.route`, `http.response.status_code`, `db.query.text` (with the `/*traceparent=...*/` comment) |
| resource | `service.name`, and from Alloy `k8s.namespace.name`, `k8s.pod.name`, `k8s.node.name` |

## Explain

A trace = one request; spans = its steps; the trace id travels in the `traceparent` header (nginx -> backend) and in the SQL comment (backend -> MySQL slow log).

## Undo

-
