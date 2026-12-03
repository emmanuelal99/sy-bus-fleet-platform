# Data model

One record per bus, stored in DynamoDB.

| Field | Example | Notes |
|-------|---------|-------|
| `vehicle_id` | `FSYO-35278` | Primary key |
| `operator` | `FSYO` | Bus company code |
| `line` | `X1` | Route name |
| `lat`, `lon` | `53.41`, `-1.42` | Position |
| `bearing` | `90` | Direction, if given |
| `recorded_at` | `2026-12-03T18:42:07Z` | When the bus reported |
| `expires_at` | Unix time + 10 minutes | DynamoDB TTL, removes buses that stop reporting |