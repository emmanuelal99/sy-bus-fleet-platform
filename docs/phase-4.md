# Phase 4 – ECS Fargate services and deploy pipeline

**Goal:** run the collector and the Fleet API on AWS Fargate behind a load balancer, deploy every merge to `main` automatically, and prove that a bad release rolls itself back.

**Result:** both services run on Fargate (ARM, smallest size). Every merge is tested, scanned, signed, verified and rolled out with no manual steps. Two kinds of bad release were rolled back automatically.

---

## What I built

```mermaid
flowchart LR
    BODS[BODS live bus feed] -->|HTTPS, API key from Secrets Manager| C[Collector task<br/>Fargate, 1 task]
    C -->|BatchWriteItem only| DB[(DynamoDB<br/>bus_positions)]
    U[Client] -->|HTTP 80<br/>CloudFront only from Phase 5| ALB[Application Load Balancer]
    ALB -->|8080, from ALB security group only| A[Fleet API tasks<br/>Fargate, 1-6 tasks]
    A -->|Scan / GetItem only| DB
    AS[Autoscaling<br/>CPU 60% + requests per task] -.-> A
    AL[5xx alarm] -.->|rollback trigger| A
```

| Part | Terraform file | What it does |
|---|---|---|
| ECS cluster | `app/ecs.tf` | Container Insights on, so CPU, memory and task counts are visible during load tests |
| Task definitions | `app/ecs.tf` | ARM64, 0.25 vCPU / 0.5 GB, read-only root filesystem, non-root user, small writable `/tmp` |
| Services | `app/ecs.tf` | Rolling deploy, circuit breaker with rollback, alarm-based rollback for the API |
| IAM roles | `app/ecs_iam.tf` | One execution role, one task role per service, all with the workload permissions boundary |
| Load balancer | `app/alb.tf` | ALB, target group with a `/health` check, HTTP listener, invalid headers dropped |
| Autoscaling | `app/autoscaling.tf` | API between 1 and 6 tasks, on CPU and on requests per task |
| Rollback alarm | `app/alarms.tf` | Fires when the API returns 10+ server errors a minute for 2 minutes |
| Deploy role | `bootstrap/deploy_role.tf` | Separate OIDC role that can push images and update services only |
| Deploy pipeline | `.github/workflows/deploy.yml` | Verify signature → copy to ECR → new task definition → roll out → fail on rollback |

---

## Decisions and why

| Decision | Why | Trade-off |
|---|---|---|
| **Tasks in public subnets with a public IP, no NAT gateway** | A NAT gateway costs about $35+ a month just to exist. Security groups block all inbound traffic except ALB → API, and the collector accepts nothing at all. | Tasks have a public IP, but the security group only accepts the ALB, so nobody can reach it directly (see test d). In production I'd use a NAT gateway or VPC endpoints. |
| **ARM (Graviton), smallest Fargate size** | About 20% cheaper, and CI already builds arm64 images on a native ARM runner. | Small tasks, so autoscaling does the heavy lifting. |
| **Separate execution and task roles, one task role per service** | ECS uses the execution role before my code runs (pull the image, write logs, fetch the secret). My code uses the task role. The API can only read the table and the collector can only write to it. | More roles to manage. |
| **Rolling deploy with circuit breaker and alarm rollback** | Built into ECS: no CodeDeploy and no second target group. It catches two different failures: tasks that never get healthy, and tasks that run but return errors. | Not blue/green, but rollback is automatic. |
| **Terraform owns the infrastructure, the pipeline owns the image** | `ignore_changes = [task_definition, desired_count]` stops Terraform undoing deploys and autoscaling. The deploy role cannot change infrastructure. | Container setting changes made in Terraform go live on the next deploy. |
| **Deploy by digest, after verifying the cosign signature** | Only the exact image that CI built, scanned with Trivy and signed on `main` can run. The image is copied to ECR with `crane copy`, which keeps the same digest, and the pipeline checks that it did. | A few extra pipeline steps. |
| **A third OIDC role for deploys, created in the bootstrap layer** | It can push images, register task definitions and update the two services, and pass only the project's ECS roles. Only the `production` GitHub environment (main branch only) can use it. The Terraform apply role is explicitly denied from editing it, so the pipeline can never widen its own deploy rights. | One more role to manage. |
| **Continuous deployment (no reviewer on `production`)** | Every image has already passed tests, Bandit, Gitleaks, Trivy and signing. Infrastructure changes still need my approval through the `infra` environment. | A merged change goes live without a second approval. |
| **Collector runs exactly 1 task** | One poller is enough. Two overlapping during a deploy is safe, because writes overwrite by vehicle ID. | At worst a short gap in fresh data. |
| **Health check `/health` includes DynamoDB** | A task that cannot reach its database is taken out of service, not just one that has crashed. | A few extra DescribeTable calls. |
| **Temporary test access added from the terminal, never in Terraform** | My IP never ends up in the public repo or the public Actions logs. Terraform manages each rule separately, so it ignores these. All temporary rules shared one description, so they were removed in one command. | I had to remember to remove them (done in test e). |
| **First images seeded by hand as `initial`** | ECS needs an image when Terraform first creates the services. I verified the signatures before copying. After that, the pipeline handles every image. | One manual step, done once. |

---

## How a deploy works

1. A pull request is merged to `main`.
2. **CI** runs: Ruff, pytest, Bandit, Gitleaks, then builds the arm64 images, scans them with Trivy, pushes them to GHCR and signs them with cosign (keyless) plus an SBOM attestation.
3. When CI succeeds, **Deploy** starts (one job per service):
   - checks the image signature was made by `ci.yml` on `refs/heads/main`
   - logs in to AWS with the deploy role through OIDC (no stored keys)
   - copies the image to ECR and checks the digest has not changed
   - registers a new task definition revision pointing at the **digest**, with `APP_VERSION` set to the commit SHA
   - updates the service and waits
   - **fails the job if ECS rolled back**, instead of reporting success once the service settles

`/version` returns the commit SHA, so I can always see exactly which commit is live.

The supply-chain steps from a deploy job (`gh run watch`):

```text
✓ Check the commit SHA
✓ Install cosign
✓ Install crane
✓ Log in to GHCR (read only)
✓ Find the image digest
✓ Verify the signature (only images signed by CI on main)
✓ Log in to AWS (deploy role)
✓ Copy the image to ECR (same digest)
✓ Register a new task definition revision
✓ Roll out and wait
```

Both services running in the cluster, and the API task healthy in the target group:

![ECS cluster with both services running](evidence/phase-4/bus-fleet-cluster.png)
![Target group with a healthy API task](evidence/phase-4/bus-fleet-target_group.png)

Testing through the load balancer from AWS CloudShell:

```text
$ for i in 1 2 3 4 5; do curl -s -m 5 "http://$ALB/health"; echo; done
{"status":"ok"}
{"status":"ok"}
{"status":"ok"}
{"status":"ok"}
{"status":"ok"}
$ curl -s "http://$ALB/version"
{"version":"56710d6c13aa4ddec0b00efbb3892c6510750851"}
$ curl -s "http://$ALB/buses" | head -c 200
{"count":98,"buses":[{"vehicle_id":"GLCS-YX22_OGJ","operator":"GLCS","line":"7","lat":53.499101,"lon":-1.458863,...
```

---

## Proving automatic rollback

### Test 1 – a release that never gets healthy (circuit breaker)

I changed the API Dockerfile so the app listened on port **8081** instead of 8080. Everything else looked normal and **CI passed**, which is the point: tests cannot catch every bad release.

![The deliberately broken release passed all 12 CI checks](evidence/phase-4/rollback-test-ci-passed.png)

- ECS started the new task, the ALB health check on port 8080 got no answer, and the task was replaced. After repeated failures the circuit breaker tripped.
- ECS rolled back to task definition revision 2.
- The Deploy (api) job failed with: `ECS rolled back to …/bus-fleet-api:2. The new version was not healthy.`
- The old task kept running throughout, because ECS only stops old tasks once new ones are healthy (minimum healthy 100%). Users stay on the working version while the bad one fails.
- I then reverted the change, and the next deploy went green.

The failed job's annotation:

```text
ECS rolled back to arn:aws:ecs:eu-west-2:<account-id>:task-definition/bus-fleet-api:2. The new version was not healthy.
```

![ECS events showing the circuit breaker](evidence/phase-4/ecs-rollback.png)

### Test 2 – a release that runs but returns errors (alarm)

I redeployed the current version and, while the deployment was running, forced the `bus-fleet-api-5xx` alarm into ALARM with `aws cloudwatch set-alarm-state`. ECS saw the alarm and rolled back in about a minute. The alarm went back to OK by itself, because there were no real errors.

![ECS events showing the alarm rollback](evidence/phase-4/alarm-rollback.png)

| Test | What went wrong | What caught it | Result |
|---|---|---|---|
| 1 | Release could not pass health checks | Deployment circuit breaker | Rolled back automatically; old task kept serving |
| 2 | Release returned errors (simulated) | CloudWatch alarm on the service | Rolled back in about 1 minute |

---

## Security tests

| Test | How | Result |
|---|---|---|
| a. Least privilege | `aws iam simulate-principal-policy` on both task roles | API: Scan allowed, PutItem and DeleteTable denied. Collector: BatchWriteItem allowed, Scan denied. |
| b. Secret never exposed | `describe-task-definition` | Only the Secrets Manager ARN is stored; the value is fetched by the execution role at start-up |
| c. Bad input rejected | `curl` with `<script>` and `' OR 1=1` | `422`, `422`, and `200` for a normal request |
| d. Tasks not directly reachable | API security group rule `api_from_alb`, plus `curl` to a task's public IP on 8080 | Port 8080 only accepts the ALB's security group, so a task's public IP cannot be used to skip the load balancer. (My laptop's test timed out, but my network also blocks plain HTTP, so the security group rule is the real control.) |
| e. ALB closed again | Removed all temporary rules, then `curl` | Timed out; only CloudFront's address list remains |

![Policy simulator results](evidence/phase-4/least-privilege.png)

The collector's secret, as stored in the task definition (only a reference):

```text
$ aws ecs describe-task-definition --task-definition bus-fleet-collector --query "taskDefinition.containerDefinitions[0].secrets"
[
    {
        "name": "BODS_API_KEY",
        "valueFrom": "arn:aws:secretsmanager:eu-west-2:<account-id>:secret:bus-fleet/bods-api-key-XXXXXX"
    }
]
```

Input validation, from CloudShell:

```text
$ curl -s -o /dev/null -w "%{http_code}\n" "http://$ALB/buses?line=%3Cscript%3E"
422
$ curl -s -o /dev/null -w "%{http_code}\n" "http://$ALB/buses/x%27%20OR%201=1"
422
$ curl -s -o /dev/null -w "%{http_code}\n" "http://$ALB/buses?line=1"
200
```

After removing every temporary rule, from the same CloudShell that reached the API earlier:

```text
$ curl -m 5 "http://$ALB/health"
curl: (28) Connection timed out after 5001 milliseconds
```

The WAF flood test moves to Phase 5, where WAF is created.

---

## Troubleshooting (what went wrong and how I fixed it)

**1. The first deploy failed before the infrastructure existed.**
Merging started both the Terraform apply (waiting for my approval) and CI. Deploy runs when CI finishes, so it tried to update services that did not exist yet. Fix: approve the apply, then re-run the failed deploy jobs. Re-runs are safe because the copy step skips images already in ECR. Lesson: approve infrastructure changes promptly, or order the workflows.

**2. Requests to the ALB timed out from my laptop.**
The security group rule, route tables and subnets were all correct, and requests from AWS CloudShell worked. A control test (`curl http://neverssl.com`) also timed out, which showed my own network was blocking plain HTTP on port 80. I finished the tests from CloudShell. From Phase 5 visitors use HTTPS through CloudFront, so this does not affect the live site.

**3. CloudShell's IP changed overnight.**
CloudShell gets a new public IP when its session restarts, so I had to allow a new address, and temporary rules started to pile up. Because every rule had the same description, one command removed them all. Lesson: temporary access needs a clean-up plan.

**4. The policy simulator said "explicitDeny" for everything.**
The live services clearly worked, so the simulator was wrong for my setup. `OrganizationsDecisionDetail` showed the deny came from my landing zone's **region-restriction SCP**: the simulator does not send `aws:RequestedRegion` unless you add it. With `--context-entries` for `eu-west-2`, the results matched real behaviour. This shows the layers at work: an action is only allowed if the SCP, the permissions boundary and the role policy all allow it.

**5. A zsh quirk broke an ARN.**
In zsh, `$ACCT:role` is read as a variable modifier (`:r`), which produced `…589ole`. Writing `${ACCT}:role` fixed it.

**6. A merge commit needed `git revert -m 1`.**
The rollback test was merged with a merge commit, so the revert needed `-m 1` to say which side to keep. I now use squash merges for test changes.

---

## Cost

| Item | About, if left running all month |
|---|---|
| Application Load Balancer | $18–20 |
| Fargate ARM (API + collector, 0.25 vCPU each) | $15 |
| Public IPv4 addresses (ALB + tasks) | $15 |
| Container Insights, logs, alarm | $2–4 |
| **Total** | **about $50 a month (about $1.60 a day)** |

To keep costs down I pause the tasks between sessions (autoscaling min/max 0 and collector desired count 0), and the app layer can be destroyed completely (Phase 8).

---

## What's next

- **Phase 5:** public site with the Leaflet map, CloudFront and WAF in front of the ALB, custom domain with HTTPS. The ALB already accepts traffic from CloudFront only.
- **Phase 6:** CloudWatch dashboard, feed-freshness metric and email alerts on my own alarms.
- **Phase 7:** k6 load tests to tune the autoscaling targets.
