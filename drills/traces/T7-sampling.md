# T7: Head sampling

**Owner:** expense (their trace volume)

## Do

```bash
kubectl -n expense edit configmap frontend-nginx
#  http level (next to the log_format):   split_clients "$request_id" $sampled { 10% on; * off; }
#  in location /api/:  otel_trace on;  ->  otel_trace $sampled;
kubectl -n expense rollout restart deploy/frontend
k6 run -e DOMAIN=$DOMAIN load/journey.js
```
Then make one failing request (e.g. POST /api/expenses with a negative amount in the browser).

## Watch

| Look at | Expected |
| --- | --- |
| traces per minute | ~10 % of before |
| exemplar dots | fewer (an exemplar needs a sampled trace) |
| the one error | its trace is probably missing |

## Explain

Head sampling decides at the start, before anyone knows the request will be slow or fail. Tail sampling decides after the whole trace is seen: it needs one place that sees every span of a trace, which a per-node collector (our Alloy DaemonSet) is not.

## Undo

`terraform apply` restores the ConfigMap; `kubectl -n expense rollout restart deploy/frontend`.
