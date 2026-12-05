# SnapOrtho notification runbook

## Required production configuration

Set `SUPABASE_DATABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `ADMIN_API_KEY`,
`APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_BUNDLE_ID`, and `APNS_ENVIRONMENT`.

Private key (one of):

- `APNS_KEY_PATH` — path to the `.p8` file inside the runtime container
- `APNS_PRIVATE_KEY` — PEM contents (multiline or single-line with `\n`; base64-of-PEM also accepted)

`APNS_ENVIRONMENT` is the **default** environment (`production` or `sandbox`).
The process configures **both** sandbox and production APNs clients with the same
signing credentials. Endpoint selection is always driven by the registration row’s
`environment` column — never by guessing or by a single fixed client alone.

`APNS_BUNDLE_ID` must be `com.alexbaur.Snap-Ortho` for the current app target.

Never put secret values, raw device tokens, authorization headers, or notification
content containing PHI in logs or tickets.

## Database source of truth

| Item | Value |
|------|--------|
| Table | `user_device_tokens` (Supabase Postgres via Fluent DB id `.notifications`) |
| Model | `UserDeviceToken` |
| Unique key | `(token_hash, environment)` |
| Token storage | plaintext `token` + SHA-256 `token_hash` |
| Environments | `sandbox` \| `production` (CHECK constraint) |
| Delivery log | `notification_delivery_attempts` |

Legacy Amazon RDS `devices` is best-effort dual-write only and is **not** used for sends.

## Exact-device smoke test

1. Install a signed build on a physical device and confirm the embedded
   `aps-environment` entitlement. Development builds register as `sandbox`;
   TestFlight/App Store builds register as `production`.
2. Sign in, grant notifications, and confirm the backend records one active row
   with the expected user, environment, `receive_notifications=true`.
3. List masked candidates (admin):

```bash
curl -sS -H "X-Admin-Key: $ADMIN_API_KEY" \
  "https://api.snap-ortho.com/admin/notifications/registrations?environment=sandbox&limit=20"
```

4. Send to **one exact** registration UUID (preferred):

```bash
curl -sS -X POST "https://api.snap-ortho.com/admin/push/test" \
  -H "X-Admin-Key: $ADMIN_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "registrationId": "<exact registration UUID>",
    "title": "SnapOrtho Test",
    "body": "APNs test notification",
    "deeplink": "snaportho://notifications/test"
  }'
```

Legacy alternative (exact raw token + environment):

```bash
curl -sS -X POST "https://api.snap-ortho.com/admin/notifications/test" \
  -H "X-Admin-Key: $ADMIN_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "deviceToken": "<64-char hex>",
    "environment": "sandbox",
    "title": "SnapOrtho Test",
    "body": "APNs test notification",
    "deeplink": "snaportho://notifications/test"
  }'
```

5. Require `target_count=1` in the pre-send log. Stop if the target is inactive,
   opted out, invalidated, or its environment is not configured.
6. Check `notification_delivery_attempts` for status, `apns_id`, and metadata
   (`apns_environment`, `apns_topic`, `registration_disabled`).
   HTTP 200 means the backend completed the send path and APNs accepted the request.
   Device display is a separate confirmation step.

### What the exact test route rejects

- Missing `registrationId`
- Unknown `registrationId`
- Disabled / invalidated registration
- `receive_notifications = false`
- Unknown or unconfigured APNs environment
- Never falls back to another device or “first row in the table”

## Diagnostics

- `BadDeviceToken` / `Unregistered` / `DeviceTokenNotForTopic`: registration is disabled; do not retry that row.
- `ExpiredProviderToken` / `InvalidProviderToken` / `TooManyProviderTokenUpdates`: fix key/team IDs; do not disable devices.
- `MissingTopic` / `TopicDisallowed`: verify bundle ID and key capabilities.
- Rate limit, timeout, network, TLS, APNs 5xx: transient; do not disable.

## Scheduled delivery

`CandidateSchedulerJob` maintains candidate state and can automatically generate
learning candidates and dispatch due candidates. Automation is opt-in:

| Variable | Default | Purpose |
|---|---:|---|
| `NOTIFICATION_AUTOMATION_ENABLED` | `false` | Master kill switch |
| `NOTIFICATION_AUTOMATION_DRY_RUN` | `true` | Report eligibility without writes or sends |
| `NOTIFICATION_AUTOMATION_INTERVAL_MINUTES` | `15` | Scheduler cadence |
| `NOTIFICATION_GENERATION_LIMIT` | `100` | Maximum users evaluated per cycle |
| `NOTIFICATION_DISPATCH_LIMIT` | `50` | Maximum due candidate rows fetched per cycle |
| `NOTIFICATION_PILOT_KEY` | unset | Frozen pilot cohort; required whenever production automation is enabled |

When fully enabled, each cycle acquires a transaction-scoped Postgres advisory
lock, generates candidates, and processes due candidates. If another Vapor
instance holds the lock, the cycle exits without generating or sending. The lock
is automatically released when the transaction completes, the connection is
lost, or the process exits. A failed cycle is retried at the next interval.

The existing preference, holdout, cooldown, rolling seven-day cap, ranking, and APNs
checks remain in force. Manual generation and processing commands remain
available for diagnostics. Never test scheduling through the broadcast route.

Non-system notifications are limited to one APNs-accepted user-level delivery in any
rolling 168-hour window. Failed and skipped sends do not consume the allowance. The
dispatch pass rechecks the delivery ledger immediately before sending; calendar week
boundaries cannot reset this limit.

### Freeze the 100-user pilot

The enrollment command requires 100 authenticated production users with a token seen in
the last 90 days, a profile, notification permission, no permanent holdout, and no
successful growth send in the preceding seven days. It deterministically freezes exactly
20 holdout and 80 treatment users. It is dry-run by default:

```bash
swift run SnapOrthoBackend enroll-notification-pilot \
  --pilot-key engagement_push_v1_2026_08

swift run SnapOrthoBackend enroll-notification-pilot \
  --pilot-key engagement_push_v1_2026_08 --commit
```

Never reuse a pilot key or replace users after the cohort is frozen. Set the same key as
`NOTIFICATION_PILOT_KEY`; candidate generation and dispatch both reject users who are not
active treatment members. Holdout users remain queryable for outcome analysis but receive
no growth notifications.

### Staged activation

Deploy first with:

```text
NOTIFICATION_AUTOMATION_ENABLED=false
NOTIFICATION_AUTOMATION_DRY_RUN=true
NOTIFICATION_GENERATION_LIMIT=10
NOTIFICATION_DISPATCH_LIMIT=10
NOTIFICATION_PILOT_KEY=engagement_push_v1_2026_08
```

Seed templates once with
`swift run SnapOrthoBackend seed-notification-templates`. Then enable reporting
without sends:

```text
NOTIFICATION_AUTOMATION_ENABLED=true
NOTIFICATION_AUTOMATION_DRY_RUN=true
```

After reviewing at least one cycle's aggregate eligibility counts, start the
small production batch:

```text
NOTIFICATION_AUTOMATION_ENABLED=true
NOTIFICATION_AUTOMATION_DRY_RUN=false
NOTIFICATION_GENERATION_LIMIT=10
NOTIFICATION_DISPATCH_LIMIT=10
```

Restart the service after environment changes. Verify candidate and delivery
attempt rows before increasing either limit.

### Emergency stop

Set `NOTIFICATION_AUTOMATION_ENABLED=false` and restart the service. Existing
pending candidates remain pending but will not be automatically dispatched. To
neutralize them:

```sql
UPDATE notification_candidates
SET status = 'expired'
WHERE status = 'pending';
```

## EC2 verification (safe)

```bash
# Deployed commit (adjust path to your checkout)
cd /path/to/snaporthobackend && git rev-parse HEAD

# Service status (name may vary — inspect with systemctl list-units | grep -i vapor)
systemctl status snaportho-backend   # or docker compose ps

# Confirm APNs env vars are present without printing values
printenv | grep -E '^(APNS_|ADMIN_API_KEY|SUPABASE_DATABASE_URL)=' | sed 's/=.*/=<set>/'

# Key file exists and is readable by the service user
sudo -u vapor test -r "${APNS_KEY_PATH:-/etc/apns/AuthKey_*.p8}" && echo key_readable=yes

# Clock skew (JWT auth fails if server time is badly wrong)
date -u; timedatectl status 2>/dev/null | head -5

# Outbound APNs reachability (TLS only — does not send a push)
curl -sS -o /dev/null -w "%{http_code}\n" --connect-timeout 5 https://api.push.apple.com
curl -sS -o /dev/null -w "%{http_code}\n" --connect-timeout 5 https://api.sandbox.push.apple.com

# Recent APNs / registration logs (redact tokens if any appear)
journalctl -u snaportho-backend -n 200 --no-pager | grep -E 'APNS|device/register|notification_presend|Admin exact' | tail -50

# Restart after config changes
sudo systemctl restart snaportho-backend
# or: docker compose restart app
```

### Inspect registrations in Supabase (SQL)

```sql
SELECT
  id AS registration_id,
  user_id,
  environment,
  platform,
  receive_notifications,
  invalidated_at IS NULL AS enabled,
  left(token, 8) || '…' || right(token, 4) AS masked_token,
  left(token_hash, 12) AS token_hash_prefix,
  app_version,
  last_seen_at,
  created_at,
  updated_at
FROM user_device_tokens
WHERE invalidated_at IS NULL
ORDER BY last_seen_at DESC
LIMIT 50;

SELECT environment, count(*) FILTER (WHERE invalidated_at IS NULL) AS active
FROM user_device_tokens
GROUP BY environment;
```

### Confirm a send attempt

```sql
SELECT
  id,
  device_token_id,
  status,
  apns_id,
  error_code,
  error_message,
  metadata,
  created_at,
  sent_at
FROM notification_delivery_attempts
WHERE device_token_id = '<registration uuid>'
ORDER BY created_at DESC
LIMIT 5;
```

## Deployment and rollback

Record the deployed Git SHA, run the health endpoint (`GET /`), and inspect
startup logs for:

```text
✅ APNS configured default=… configured=[production,sandbox] topic=com.alexbaur.Snap-Ortho
✅ Supabase notifications DB configured
[notification-automation] enabled=… dry_run=… interval_minutes=… generation_limit=… dispatch_limit=…
```

Rollback by redeploying the previous known-good image/SHA. Do not drop notification tables.
