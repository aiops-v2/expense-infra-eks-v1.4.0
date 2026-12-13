#!/usr/bin/env bash
# The ALB's own view of ONE request: its three times from the ALB access log in S3.
#
#   scripts/alb-request.sh Root=1-67a1b2c3-0123456789abcdef01234567
#
# The id: response header X-Amzn-Trace-Id (DevTools), or amzn_trace_id in the frontend's log line
# (Expense / Request journey -> One request). Run on the workstation (aws CLI, python3).
#
# The ALB writes a gzip file about EVERY 5 MINUTES per node, one line per request: a request from
# the last minutes is not there yet. This script reads the files of the last 15 minutes.
# Fields are parsed with python3 shlex (quoted fields contain spaces), positions from the AWS docs
# "Access log entries" for Application Load Balancers:
#   1 type  2 time  3 elb  4 client:port  5 target:port  6 request_processing_time
#   7 target_processing_time  8 response_processing_time  9 elb_status_code  10 target_status_code
#   11 received_bytes  12 sent_bytes  13 "request"  14 "user_agent"  ...  18 "trace_id"
# -1 in a time field = the ALB couldn't reach a target, or the target closed the connection.
#
# Bucket: <project>-alb-logs-<account>-<region> (terraform output alb_logs_bucket); override with
# ALB_LOGS_BUCKET=... and AWS_REGION=... if yours differ.
set -euo pipefail

ID="${1:-}"
case "$ID" in
  Root=1-*) ;;
  1-*) ID="Root=$ID" ;;
  *) echo "usage: $0 Root=1-xxxxxxxx-xxxxxxxxxxxxxxxxxxxxxxxx   (X-Amzn-Trace-Id of the request)" >&2; exit 2 ;;
esac
# Only the Root part is in the log line's trace_id field (it may carry ;Self=... too)
ROOT="${ID%%;*}"

command -v aws >/dev/null || { echo "aws CLI not found" >&2; exit 2; }
command -v python3 >/dev/null || { echo "python3 not found" >&2; exit 2; }

REGION="${AWS_REGION:-$(aws configure get region 2>/dev/null || true)}"
[ -n "$REGION" ] || REGION="$(curl -fs -m 2 -H "X-aws-ec2-metadata-token: $(curl -fs -m 2 -X PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60')" http://169.254.169.254/latest/meta-data/placement/region || true)"
[ -n "$REGION" ] || { echo "no region: set AWS_REGION" >&2; exit 2; }
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="${ALB_LOGS_BUCKET:-${PROJECT:-expense}-alb-logs-$ACCOUNT-$REGION}"
PREFIX="alb/AWSLogs/$ACCOUNT/elasticloadbalancing/$REGION"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# File names end in _<end time, UTC, yyyymmddThhmmZ>_<ip>_<random>.log.gz: keep the last 15 minutes.
# Today's folder, and yesterday's right after midnight (UTC).
SINCE="$(date -u -d '15 minutes ago' +%Y%m%dT%H%MZ)"
for DAY in "$(date -u -d '15 minutes ago' +%Y/%m/%d)" "$(date -u +%Y/%m/%d)"; do
  aws s3 ls "s3://$BUCKET/$PREFIX/$DAY/" 2>/dev/null | awk '{print $4}' | sed "s|^|$DAY/|"
done | sort -u | while read -r key; do
  end="$(basename "$key" | awk -F_ '{print $(NF-2)}')"
  [[ "$end" > "$SINCE" || "$end" == "$SINCE" ]] && echo "$key"
done >"$WORK/keys"

if [ ! -s "$WORK/keys" ]; then
  echo "No ALB log files from the last 15 minutes in s3://$BUCKET/$PREFIX/."
  echo "ALB writes every ~5 minutes; try again. (Access logs on? terraform output alb_logs_bucket)"
  exit 1
fi
echo "Searching $(wc -l <"$WORK/keys") file(s) in s3://$BUCKET/$PREFIX/ for $ROOT ..."
while read -r key; do
  aws s3 cp --quiet "s3://$BUCKET/$PREFIX/$key" - | zcat | grep -F "\"$ROOT" || true
done <"$WORK/keys" >"$WORK/lines"

if [ ! -s "$WORK/lines" ]; then
  echo "Not found. ALB writes every ~5 minutes; try again (the request must be older than ~5 minutes)."
  exit 1
fi

ROOT="$ROOT" python3 - "$WORK/lines" <<'PY'
import os, shlex, sys

root = os.environ["ROOT"]
for line in open(sys.argv[1], encoding="utf-8"):
    f = shlex.split(line)
    if len(f) < 18:
        continue
    req, tgt, resp = (float(x) for x in f[5:8])
    print(f"""
time                      {f[1]}
client -> target          {f[3]} -> {f[4]}
request                   {f[12]}
ALB status / target       {f[8]} / {f[9]}
bytes received / sent     {f[10]} / {f[11]}   (from the client / to the client)
trace_id                  {f[17]}

request_processing_time   {req:.3f} s   (ALB: request received -> sent to the target)
target_processing_time    {tgt:.3f} s   (sent to the target -> first response byte back)
response_processing_time  {resp:.3f} s   (first byte back -> response sent to the client)
""")
    if -1 in (req, tgt, resp):
        print("-1 = the ALB couldn't reach a target, or the target closed the connection.")
        continue
    print(f"""ALB itself               = request + response processing  = {(req + resp) * 1000:.1f} ms
ALB -> frontend pod      = target_processing_time - nginx request_time       = {tgt * 1000:.1f} ms - <request_time x 1000>
                           (approximate: the ALB stops at the FIRST byte, nginx at the LAST)
nginx -> backend         = upstream_response_time - backend responseTime (from the two log lines)

The frontend's log line of this request (Grafana -> Explore -> Loki); its request_id (and
trace_id) find the backend's line and the trace:
  {{namespace="expense"}} |= "{root.split('=', 1)[1]}"
""")
PY
